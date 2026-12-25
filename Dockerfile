# Palworld server image for Flux, Windows server under Wine, for UE4SS mods.
#
# The Linux image (runonflux/palworld-server-flux) stays the recommended one. This one adds UE4SS
# and costs more CPU and memory. It is a separate image on purpose: publishing it never restarts
# a server that runs the Linux one.
#
# The guard, supervisor and scheduled restart are NOT copied into this repository. They come from
# the published Linux image, pinned by digest, with patches/flux-scripts-wine.patch on top; the
# build fails if the patch stops applying. To take a newer version of them, change the digest.
#
# The base is upstream's "-wine" tag of a stable release, never :latest and never :dev.
ARG PALWORLD_VERSION=v2.8.3
ARG FLUX_SCRIPTS_IMAGE=runonflux/palworld-server-flux@sha256:08eb88f88e4204d9a777429ae01d6ee0c6eaecbb0b925ae1efda978d737a5f64

FROM ${FLUX_SCRIPTS_IMAGE} AS flux-image

FROM debian:13-slim AS flux-scripts
RUN apt-get update -y && apt-get install -y --no-install-recommends patch && rm -rf /var/lib/apt/lists/*
COPY --from=flux-image /home/steam/server/flux-lib.sh /home/steam/server/flux-guard.sh \
     /home/steam/server/flux-reboot.sh /home/steam/server/flux-entrypoint.sh /work/scripts/
COPY --from=flux-image /home/steam/server/PalWorldSettings.default.ini /work/scripts/
COPY patches/flux-scripts-wine.patch /work/
RUN cd /work && patch -p1 --fuzz=0 --no-backup-if-mismatch < flux-scripts-wine.patch
RUN grep -q 'flux_wine_layout() {' /work/scripts/flux-lib.sh && grep -q '^  flux_wine_layout$' /work/scripts/flux-entrypoint.sh

FROM thijsvanloef/palworld-server-docker:${PALWORLD_VERSION}-wine

ARG PALWORLD_VERSION=v2.8.3
ARG FLUX_IMAGE_VERSION=dev

# Upstream ships WineHQ's wine without fsync. Replaced by a Wine-tkg build that has it.
RUN apt-get update -y && \
    apt-get upgrade -y --no-install-recommends && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

ARG WINE_TKG_VERSION=10.0
ARG WINE_TKG_SHA256=fe9b45a6ac181c7fe6290ea83e3a6d4abb8ca08d79236ffd95ede5413a9faa80

USER root
RUN set -eu; \
    apt-get update; apt-get install -y --no-install-recommends xz-utils; \
    pkg="wine-${WINE_TKG_VERSION}-staging-tkg-amd64-wow64"; \
    curl -fsSL -o "/tmp/${pkg}.tar.xz" \
      "https://github.com/Kron4ek/Wine-Builds/releases/download/${WINE_TKG_VERSION}/${pkg}.tar.xz"; \
    echo "${WINE_TKG_SHA256}  /tmp/${pkg}.tar.xz" | sha256sum -c -; \
    tar -xJf "/tmp/${pkg}.tar.xz" -C /opt; mv "/opt/${pkg}" /opt/wine-tkg; rm "/tmp/${pkg}.tar.xz"; \
    apt-get purge -y winehq-stable wine-stable wine-stable-amd64 wine-stable-i386; \
    apt-get clean; rm -rf /var/lib/apt/lists/* /opt/wine-stable; \
    for b in wine wineserver wineboot winecfg winepath regedit; do ln -sf "/opt/wine-tkg/bin/$b" "/usr/bin/$b"; done; \
    rm -rf /opt/wine; mkdir -p /opt/wine; chown steam:wine /opt/wine; chmod 2770 /opt/wine

ENV PATH=/opt/wine-tkg/bin:${PATH} \
    WINEFSYNC=1 \
    WINEESYNC=1

# The prefix is made again by the Wine that will run it, with the same runtime upstream installs.
RUN set -eu; wine --version | grep -q '^wine-10\.0'; \
    su steam -c "PATH=/opt/wine-tkg/bin:\$PATH /usr/local/bin/update-wine-rt"; \
    test -f /opt/wine/.vcrun2022-installed

# Upstream behaviours that do not fit a Flux server. Each sed is followed by a grep so an
# upstream rewrite fails the build instead of silently shipping without the fix.
# 1. Under this Wine the game's command line keeps the Unix path, so upstream's Z:\ pattern
#    finds no process.
# 2. A failed mod download (GitHub or Steam unreachable) must not stop the server from booting.
# 3. Only Pal/Saved survives a recreated container, so hand-installed mods live there.
# 4. With the two config names being one directory, upstream's migration between them would
#    rename the only GameUserSettings.ini away, and the next boot would make a new world.
RUN set -eu; cd /home/steam/server; \
    sed -i "s#printf '%s' '^Z:.*Shipping-Cmd\\\\.exe'#printf '%s' '^(Z:\\\\\\\\palworld\\\\\\\\Pal\\\\\\\\Binaries\\\\\\\\Win64\\\\\\\\|/palworld/Pal/Binaries/Win64/)PalServer-Win64-Shipping-Cmd\\\\.exe'#" helper_functions.sh; \
    grep -qF '|/palworld/Pal/Binaries/Win64/)' helper_functions.sh; \
    sed -i 's#mods-update || exit$#mods-update || LogWarn "Mods could not be updated; starting the server anyway"#' start.sh; \
    grep -qF 'starting the server anyway' start.sh; \
    sed -i 's#^native_mods_dir=.*#native_mods_dir="/palworld/Pal/Saved/NativeMods"#' mods/update.sh; \
    grep -qF 'native_mods_dir="/palworld/Pal/Saved/NativeMods"' mods/update.sh ; \
    sed -i '/^migrate_GUS() {$/a\    [ -L /palworld/Pal/Saved/Config/WindowsServer ] \&\& return 0' start.sh; \
    grep -qF '[ -L /palworld/Pal/Saved/Config/WindowsServer ] && return 0' start.sh

COPY --from=flux-scripts /work/scripts/ /home/steam/server/
RUN chmod 0755 /home/steam/server/flux-lib.sh \
                /home/steam/server/flux-guard.sh \
                /home/steam/server/flux-reboot.sh \
                /home/steam/server/flux-entrypoint.sh && \
    chmod 0644 /home/steam/server/PalWorldSettings.default.ini && \
    ln -sf /home/steam/server/flux-reboot.sh /home/steam/server/auto_reboot.sh

# Mods are opt in: upstream defaults to on, which downloads an unpinned UE4SS on every new
# container. PalSchema only comes from the Workshop, which needs a Steam account.
ENV MOD_ENABLED=false \
    MOD_ID_PALSCHEMA=none

ENV FLUX_IMAGE_VERSION=${FLUX_IMAGE_VERSION} \
    FLUX_BASE_VERSION=${PALWORLD_VERSION}

# The probe: on, one sample a minute, three strikes before it believes anything,
# and no action at all during the first five minutes or before the server has been
# seen working once. Once it decides, it warns the players in game and waits a
# minute, which also gives a server that is recovering the chance to say so.
# FLUX_GUARD_DRY_RUN=true logs the verdict and never acts.
ENV FLUX_GUARD_ENABLED=true \
    FLUX_GUARD_INTERVAL=60 \
    FLUX_GUARD_FAILURES=3 \
    FLUX_GUARD_RXQ_BYTES=65536 \
    FLUX_GUARD_MIN_UPTIME=300 \
    FLUX_GUARD_RESTART_DELAY=60 \
    FLUX_GUARD_DRY_RUN=false

# Restarts happen inside the container: PID 1 supervises the server and starts a
# fresh one in place, without the platform being involved. The platform is the
# fallback — after MAX_ATTEMPTS restarts inside WINDOW seconds the container ends
# instead, because a server that cannot stay up needs rebuilding, not restarting.
# FLUX_RESTART_MODE=container skips straight to ending the container every time.
# GRACE is how long a requested restart may take before the supervisor stops
# waiting for a polite exit.
ENV FLUX_RESTART_MODE=process \
    FLUX_RESTART_MAX_ATTEMPTS=5 \
    FLUX_RESTART_WINDOW=3600 \
    FLUX_RESTART_BACKOFF=10 \
    FLUX_RESTART_GRACE=60

# Upstream's health check is `pgrep PalServer-Linux`, which is true in both of the
# states this image exists to catch: the process is always there. Ours asks the
# same questions the guard does, so `docker inspect` and any future health-driven
# orchestration see what the players see. It does not restart anything by itself.
HEALTHCHECK --start-period=15m --interval=60s --timeout=20s --retries=3 \
    CMD /home/steam/server/flux-guard.sh --check || exit 1

ENTRYPOINT ["/home/steam/server/flux-entrypoint.sh"]
