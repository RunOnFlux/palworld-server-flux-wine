# palworld-server-flux-wine

- A push to `main` publishes `:latest`, and FluxOS restarts every server running it. Use `[skip ci]`
  for changes that are not image inputs.
- The guard, supervisor and restart scripts live in RunOnFlux/palworld-server-flux. This repository
  takes them from that published image (digest in the Dockerfile) plus
  `patches/flux-scripts-wine.patch`. Fix shared behaviour there, not here.
- Test with `tests/test-image.sh`, then boot a server: the image test does not start the game.
