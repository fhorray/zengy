# First UI

Create a simple label and button.

In an initialized Zig application with UI registered:

```zig
const ui = zengy.ui.core;
const tree = app.resources.get(ui.UiTree) orelse return error.MissingUi;
const panel = try tree.createNode(null, .{ .id = "menu", .kind = .panel });
_ = try tree.createNode(panel, .{ .id = "play", .kind = .button, .text = "Play", .action = "game.play" });
```
The UI tree lays out and paints its nodes; desktop integration sends draw commands. Headless layout tests are possible without a window. Use node IDs for long-lived references instead of assuming raw indices remain valid.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/ui/ui_core.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/ui/ui_core.zig)
- [examples/visual-ui/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/visual-ui/main.zig)
