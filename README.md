# palworld-server-flux-wine

Palworld dedicated server image for Flux Cloud that runs the **Windows** server under Wine, so that
UE4SS mods work. The Linux image,
[palworld-server-flux](https://github.com/RunOnFlux/palworld-server-flux), stays the recommended one.

Built on [thijsvanloef/palworld-server-docker](https://github.com/thijsvanloef/palworld-server-docker)
(`-wine` tag), with Wine 10 tkg (fsync) and the Flux health guard, supervisor and scheduled restart.

## Which one to run

| | Linux | Wine (this image) |
|---|---|---|
| UE4SS and Lua mods | no | yes |
| PalSchema | no | yes, uploaded by hand |
| CPU and memory, empty server | lower | about 50% more CPU and 300 MB more memory |
| Image size | about 1 GB | about 6 GB |
| PalDefender | yes | the Linux card does not apply |
| Game log file (`Pal.log`) | yes | no |

The figures were measured on an empty server. How they grow with players has not been measured.

## Mods

Mods are off by default. `MOD_ENABLED=true` downloads UE4SS from its latest GitHub release when the
server starts; `MOD_URL_UE4SS` pins one. If the download fails the server starts without it.

Put your own mods in `Pal/Saved/NativeMods/<name>/`, which survives a redeploy. A Lua mod goes in
`Pal/Saved/NativeMods/<name>/Mods/<ModFolder>/Scripts/main.lua`.

PalSchema is not installed by `MOD_ENABLED` alone: upload its GitHub release to
`Pal/Saved/NativeMods/PalSchema/Mods/PalSchema/`.

Steam Workshop mods (`MOD_IDS`) are not supported on Flux. They need a Steam login with the items
subscribed, anonymous downloads fail, and the login is stored outside the mounted volume.

## Volume and switching images

Mount `/palworld/Pal/Saved`, the same as the Linux image. `Config/WindowsServer` is a link to
`Config/LinuxServer`, so settings and the world carry over in both directions. Remove a PalDefender
`LD_PRELOAD` variable before switching to this image.

A volume that keeps the whole of `/palworld` is not supported for switching: the Linux image would
rename `GameUserSettings.ini` away.

## Tests

    docker build -t palworld-server-flux-wine:local .
    ./tests/test-image.sh
