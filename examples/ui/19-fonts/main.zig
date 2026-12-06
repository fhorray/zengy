//! Example 19: FontRegistry registration, handle resolution, metric scaling, and UiTree binding.
const std = @import("std");
const ui_core = @import("ui_core");
const harness = @import("../common/ui_example_harness.zig");

pub fn run(allocator: std.mem.Allocator) !void {
    var ctx = harness.ExampleContext.init(allocator, 640, 480);
    defer ctx.deinit();

    var font_reg = ui_core.fonts.FontRegistry.init(allocator);
    defer font_reg.deinit();

    const body_font = try font_reg.register(.{ .name = "SansUI", .base_px = 16.0, .line_height = 1.4 });
    const mono_font = try font_reg.register(.{ .name = "MonoUI", .base_px = 14.0, .line_height = 1.3 });
    ctx.rt.tree.setFontRegistry(&font_reg);

    try std.testing.expectApproxEqAbs(@as(f32, 1.5), font_reg.scaleFor(body_font, 24.0), 1e-5);
    try std.testing.expect(font_reg.fontIdFor(mono_font) > font_reg.fontIdFor(body_font));

    _ = try ctx.addLabel(null, "heading", "Typography Scale", .{
        .font_handle = body_font,
        .font_size_px = 24.0,
    });
    _ = try ctx.addLabel(null, "code_line", "status: 200 OK", .{
        .font_handle = mono_font,
        .font_size_px = 14.0,
    });

    ctx.step(1.0 / 60.0);
    _ = try ctx.paint();
    try ctx.assertCommandsNonEmpty();
}

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    try run(gpa.allocator());
}
