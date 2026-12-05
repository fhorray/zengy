# Gamepads

Read gamepad input without hardcoding one controller.

`Gamepads` contains up to four slots. Use `firstConnected()` or `get(index)` and check for disconnection. A `GamepadState` exposes `pressed`, `justPressed`, `axis`, `leftStick`, `rightStick` and `dpad`; default deadzone is 0.12. Do not retain a device pointer after disconnect; update the intended player assignment. Test with no controller connected.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/platform/input/input.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/platform/input/input.zig)
