//! Example 44: Declarative markup hot-reload replacing UiTree contents cleanly.
const std = @import("std");
const ui_core = @import("ui_core");
const ui_markup = @import("ui_markup");
const harness = @import("../common/ui_example_harness.zig");

pub fn run(allocator: std.mem.Allocator) !void {
    var ctx = harness.ExampleContext.init(allocator, 640, 480);
    defer ctx.deinit();

    const doc_v1 =
        \\<ui-document>
        \\  <panel id="hud_root">
        \\    <label id="title">Version 1</label>
        \\  </panel>
        \\</ui-document>
    ;
    try ui_markup.parseIntoTree(allocator, doc_v1, &ctx.rt.tree);
    try std.testing.expectEqualStrings("Version 1", ctx.rt.tree.nodes.items[ctx.rt.tree.findById("title").?].text);

    // Hot-reload v2 markup document by clearing and re-parsing.
    const doc_v2 =
        \\<ui-document>
        \\  <panel id="hud_root">
        \\    <label id="title">Version 2</label>
        \\    <button id="refresh" action="ui.refresh">Refresh</button>
        \\  </panel>
        \\</ui-document>
    ;
    ctx.rt.tree.clear();
    try ui_markup.parseIntoTree(allocator, doc_v2, &ctx.rt.tree);
    try std.testing.expectEqualStrings("Version 2", ctx.rt.tree.nodes.items[ctx.rt.tree.findById("title").?].text);
    try std.testing.expect(ctx.rt.tree.findById("refresh") != null);

    ctx.step(1.0 / 60.0);
    _ = try ctx.paint();
    try ctx.assertCommandsNonEmpty();
}

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    try run(gpa.allocator());
}
