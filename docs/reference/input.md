# Input

**Namespace:** `zengy.platform.input`, `platform.window`, `platform.haptics`

`InputService` handles raw window input; `KeyInput`, `MouseInput`, `Gamepads`, `InputMap`, `GamepadState` expose typed device/action state. Gamepad axes, sticks, D-pad and button transitions depend on provider. `InputRecording` and `InputPlayback` support replay. Haptics capabilities differ by device; SDL3 provider is desktop-only.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/platform/window/window.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/platform/window/window.zig)
- [src/platform/input/input.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/platform/input/input.zig)
- [src/platform/input/haptics/haptics.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/platform/input/haptics/haptics.zig)
