//! Example 27: MaterialRegistry generational handles, WGSL shader source, and parameter updates.
const std = @import("std");
const ui_core = @import("ui_core");
const harness = @import("../common/ui_example_harness.zig");

pub fn run(allocator: std.mem.Allocator) !void {
    var ctx = harness.ExampleContext.init(allocator, 640, 480);
    defer ctx.deinit();

    var mat_reg = ui_core.material.MaterialRegistry.init(allocator);
    defer mat_reg.deinit();

    const mat = try mat_reg.create(.{
        .name = "pulse_ring",
        .blend = .additive,
        .wgsl_source = "// custom ui effect",
        .params = .{ 0.5, 0.2, 0.8, 1.0 },
    });
    try std.testing.expect(mat_reg.setParams(mat, .{ 0.9, 0.4, 0.8, 1.0 }));
    try std.testing.expectEqual(@as(u64, 2), mat_reg.get(mat).?.revision);

    _ = try ctx.addPanel(null, "material_card", .{
        .width = 200,
        .height = 120,
        .material_id = mat.index + 1,
        .material_params = mat_reg.get(mat).?.params,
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
