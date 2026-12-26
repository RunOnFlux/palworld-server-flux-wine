#!/bin/bash
# Checks a built image without downloading the game: the Wine build, the patched upstream and
# Flux scripts, the settings link, and the process pattern as the container will see it.
#
#   ./tests/test-image.sh [image]        (default: palworld-server-flux-wine:local)
set -uo pipefail
IMAGE="${1:-palworld-server-flux-wine:local}"
failed=0

check() { # name, expected, actual
  if [ "$2" = "$3" ]; then printf '  ok   %s\n' "$1"; else printf '  FAIL %s: expected [%s], got [%s]\n' "$1" "$2" "$3"; failed=$((failed + 1)); fi
}
in_image() { docker run --rm --entrypoint bash "${IMAGE}" -c "cd /home/steam/server; $1" 2>&1; }

check "wine is the tkg build" yes "$(in_image 'wine --version | grep -q "^wine-10\.0" && echo yes')"
# Wine stamps a prefix with the date of its own wine.inf: upstream's prefix carries another one.
# shellcheck disable=SC2016  # expanded inside the container
check "the prefix was made by this wine, with the VC runtime" yes \
  "$(in_image '[ -f /opt/wine/.vcrun2022-installed ] && [ "$(tr -d "\r\n" </opt/wine/.update-timestamp)" = "$(stat -c %Y /opt/wine-tkg/share/wine/wine.inf)" ] && echo yes')"
# shellcheck disable=SC2016  # expanded inside the container
check "mods are off by default" "false none" "$(in_image 'echo "$MOD_ENABLED $MOD_ID_PALSCHEMA"')"

# shellcheck disable=SC2016  # expanded inside the container
pattern_test='for c in "/palworld/Pal/Binaries/Win64/PalServer-Win64-Shipping-Cmd.exe Pal" "Z:\\palworld\\Pal\\Binaries\\Win64\\PalServer-Win64-Shipping-Cmd.exe Pal" "python3 /usr/local/bin/wine-run /palworld/Pal/Binaries/Win64/PalServer-Win64-Shipping-Cmd.exe"; do grep -qE "$PATTERN" <<<"$c" && printf 1 || printf 0; done'
check "our process pattern finds the game and not its launcher" 110 "$(in_image "source ./flux-lib.sh; PATTERN=\"\$FLUX_GAME_PROCESS\"; ${pattern_test}")"
check "upstream's process pattern does too" 110 "$(in_image "source ./helper_functions.sh >/dev/null; PATTERN=\"\$(PalworldServerProcessMatch)\"; ${pattern_test}")"

layout='export FLUX_SAVED_DIR=/tmp/s FLUX_LOG=; source ./flux-lib.sh; c=/tmp/s/Config'
check "the Windows config folder is the Linux one" LinuxServer \
  "$(in_image "${layout}; flux_wine_layout; readlink \$c/WindowsServer")"
check "a blank Linux settings file does not beat a real Windows one" real \
  "$(in_image "${layout}; mkdir -p \$c/WindowsServer \$c/LinuxServer; echo real >\$c/WindowsServer/PalWorldSettings.ini; echo >\$c/LinuxServer/PalWorldSettings.ini; flux_wine_layout >/dev/null; cat \$c/LinuxServer/PalWorldSettings.ini")"

check "a failed mod update does not stop the boot" yes "$(in_image 'grep -q "starting the server anyway" start.sh && echo yes')"
check "upstream does not migrate settings across the link" yes \
  "$(in_image 'grep -qF "[ -L /palworld/Pal/Saved/Config/WindowsServer ] && return 0" start.sh && echo yes')"
check "hand installed mods are read from the save folder" yes \
  "$(in_image 'grep -qF "native_mods_dir=\"/palworld/Pal/Saved/NativeMods\"" mods/update.sh && echo yes')"
check "the nightly restart is ours" /home/steam/server/flux-reboot.sh "$(in_image 'readlink auto_reboot.sh')"
check "the entrypoint is the supervisor" '["/home/steam/server/flux-entrypoint.sh"]' \
  "$(docker inspect -f '{{json .Config.Entrypoint}}' "${IMAGE}")"

# The image is one layer copied from the build stage, so its configuration is written again in the
# Dockerfile. Whatever the stage inherits from upstream has to be there, with the same value.
stage="${IMAGE%%:*}:build-stage"
# shellcheck disable=SC2016  # expanded inside the container
base_version="$(in_image 'echo "$FLUX_BASE_VERSION"')"
docker build -q --target build --build-arg PALWORLD_VERSION="${base_version}" \
  -t "${stage}" "$(dirname "$0")/.." >/dev/null
# shellcheck disable=SC2016  # jq's variables, not the shell's
inherited='.Config | {env: [.Env[] | select(test("^(MOD_ENABLED|MOD_ID_PALSCHEMA|FLUX_)") | not)] | sort, user: .User, dir: .WorkingDir, ports: .ExposedPorts, shell: .Shell}'
config_of() { docker image inspect "$1" | jq -S ".[0] | ${inherited}"; }
check "nothing upstream configures was lost in the one layer" "$(config_of "${stage}")" "$(config_of "${IMAGE}")"
check "the health check is ours" '["CMD-SHELL","/home/steam/server/flux-guard.sh --check || exit 1"]' \
  "$(docker inspect -f '{{json .Config.Healthcheck.Test}}' "${IMAGE}")"
size="$(docker image inspect -f '{{.Size}}' "${IMAGE}")"
check "the image stays under 3.5 GB (FluxOS counts it against the container)" yes \
  "$([ "${size}" -lt 3500000000 ] && echo yes || echo "${size} bytes")"

if [ "${failed}" -gt 0 ]; then echo "${failed} test(s) failed"; exit 1; fi
echo "all image tests passed"
