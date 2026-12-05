# Haptics

Provide physical feedback on supported controllers.

Use `zengy.platform.haptics` with an active hardware provider; SDL3 integration exposes device-dependent rumble and advanced triggers. Treat haptics as optional: check capability/device connection and offer a user preference to disable it. Do not assume a controller supports every actuator. Stop effects when leaving gameplay.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/platform/input/haptics/haptics.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/platform/input/haptics/haptics.zig)
- [src/platform/backends/sdl3/input/input_sdl3.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/platform/backends/sdl3/input/input_sdl3.zig)
