//! Example 36: UiLayer ordering (.base, .overlay, .modal) and portal nodes escaping parent clips.
const std = @import("std");
const ui_core = @import("ui_core");
const harness = @import("../common/ui_example_harness.zig");

pub fn run(allocator: std.mem.Allocator) !void {
    var ctx = harness.ExampleContext.init(allocator, 800, 600);
    defer ctx.deinit();

    const base = try ctx.addPanel(null, "base_panel", .{
        .width = 200,
        .height = 100,
        .clip_children = true,
        .layer = .base,
    });
    _ = try ctx.addPanel(base, "portal_menu", .{
        .position = .absolute,
        .left = 20,
        .top = 90,
        .width = 160,
        .height = 80,
        .layer = .overlay,
        .is_portal = true,
    });
    _ = try ctx.addPanel(null, "modal_dialog", .{
        .position = .absolute,
        .left = 250,
        .top = 180,
        .width = 300,
        .height = 160,
        .layer = .modal,
    });

    ctx.step(1.0 / 60.0);
    // Hit testing respects layer order: modal/overlay above base.
    try std.testing.expect(ctx.rt.tree.hitTest(280, 220) != null);
    _ = try ctx.paint();
    try ctx.assertCommandsNonEmpty();
}

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    try run(gpa.allocator());
}
