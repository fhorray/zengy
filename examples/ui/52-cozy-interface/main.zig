//! Example 52: Soft rounded cozy interface combining corner radii, gentle transitions, and toasts.
const std = @import("std");
const ui_core = @import("ui_core");
const harness = @import("../common/ui_example_harness.zig");

pub fn run(allocator: std.mem.Allocator) !void {
    var ctx = harness.ExampleContext.init(allocator, 800, 600);
    defer ctx.deinit();

    const card = try ctx.addPanel(null, "cozy_card", .{
        .width = 320,
        .height = 180,
        .padding = 16,
        .gap = 10,
        .bg_color = .{ .r = 0.16, .g = 0.15, .b = 0.20, .a = 1.0 },
        .corner_radii = .{ 16, 16, 16, 16 },
        .shadow = .{ .offset_x = 0, .offset_y = 6, .spread = 4, .color = .{ .r = 0, .g = 0, .b = 0, .a = 0.35 } },
    });
    _ = try ctx.addLabel(card, "greeting", "Good Evening", .{ .height = 28 });
    _ = try ctx.addButton(card, "continue_btn", "Continue", "continue", .{
        .height = 40,
        .corner_radii = .{ 12, 12, 12, 12 },
        .bg_color = .{ .r = 0.38, .g = 0.62, .b = 0.56, .a = 1.0 },
    });

    try ctx.rt.transitions.start(.{
        .node = ctx.rt.tree.idOf(card).?,
        .duration_s = 0.3,
        .easing = .ease_out_cubic,
        .from_alpha = 0.0,
        .to_alpha = 1.0,
    });
    _ = try ctx.rt.toasts.push("Profile loaded", 2.0, 0);

    ctx.step(0.3);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), ctx.rt.tree.nodes.items[card].style.opacity, 1e-3);
    _ = try ctx.paint();
    try ctx.assertCommandsNonEmpty();
}

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    try run(gpa.allocator());
}
