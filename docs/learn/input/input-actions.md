# Input actions

Map game intent independently of specific hardware.

Use `InputMap` in `zengy.platform.input` to bind actions such as move or interact. Keep action IDs stable across keyboard and controller bindings. Consume a movement vector in your gameplay system and a press transition for one-shot interactions. Rebinding UI and persistence are game logic; the mapping layer is not a complete settings application.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/platform/input/input.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/platform/input/input.zig)
- [examples/visual-gamepad/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/visual-gamepad/main.zig)
