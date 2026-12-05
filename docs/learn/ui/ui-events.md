# UI events

Connect an interaction to game behavior.

Set a button action string such as `game.play`; the UI tree publishes `ui.action` through the event bus. A Zig handler subscribes to that event and interprets the action payload; the script runtime forwards `on_ui_action(payload)` if defined. Verify payload format in the example. Avoid rebuilding the entire UI tree on each frame if stable nodes suffice.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/ui/ui_core.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/ui/ui_core.zig)
- [apps/runtime/src/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/main.zig)
