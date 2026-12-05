# Camera follow

> **Availability:** SDK / desktop

Start with `zig build run-visual-camera -Dzengy-profile=desktop`. Inspect how the camera entity uses `CameraPose` and `Projection`. To implement follow, derive the eye from a player position plus fixed offset and recompute `lookAt` every update. Use an orthographic projection for a top-down camera. Follow is an exercise, not a preexisting built-in rig. Test target despawn and camera cuts.

## See also

- [Readme](../README.md)

## Source reference

- [examples/visual-camera/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/visual-camera/main.zig)
- [src/renderer/camera/camera.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/camera/camera.zig)
