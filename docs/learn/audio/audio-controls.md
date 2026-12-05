# Audio controls

Control volume, pitch/speed and spatial playback.

`AudioService` exposes `setMasterVolume`, `setVolume`, `setPaused`, `setSpeed`, `setPan`, `stop` and `isFinished`. `AudioPlayer` supports ECS-managed playback and `SpatialListener` provides listener position and right vector. Spatial response and optional controls depend on provider support. Clamp game settings sensibly and provide a mute option.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/audio/audio.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/audio/audio.zig)
