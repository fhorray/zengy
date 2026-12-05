# Simple UI

> **Availability:** SDK / desktop

Run `zig build run-visual-ui -Dzengy-profile=desktop`. Create a panel with a label and button; assign an action string; subscribe to `ui.action`. Update the label or a resource on click. For a headless smoke check use `zengy test-scenario`. Verify pointer hit testing and keyboard focus independently.

## See also

- [Readme](../README.md)

## Source reference

- [examples/visual-ui/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/visual-ui/main.zig)
- [src/ui/ui_core.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/ui/ui_core.zig)
