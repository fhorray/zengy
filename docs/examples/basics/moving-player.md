# Moving player

> **Availability:** Beginner / script

Use the first game starter; change the speed to 200 and change the rectangle color. Add a second rectangle inside `update(dt)` at a fixed position. Then add bounds clamping with `max(0, min(x, 1280 - 64))` and the equivalent Y bound. Expected: movement independent of frame rate and the player stays inside the window. This is a screen-space prototype, not physics.

## See also

- [Readme](../README.md)

## Source reference

- [tools/cli/project.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/project.zig)
