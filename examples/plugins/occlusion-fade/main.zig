//! Headless occlusion fade plugin contract for camera-to-focus sight lines and material state.

const std = @import("std");
const engine = @import("engine");

/// Two-dimensional point in world space.
pub const Vec2 = struct { x: f32, y: f32 };

/// Axis-aligned world-space box which may fade when it blocks the active sight line.
pub const Occluder = struct {
    min: Vec2,
    max: Vec2,
};

/// Alpha value intended for a renderer material or visibility adapter.
pub const FadeState = struct {
    alpha: f32 = 1.0,
};

/// Camera-to-focus line supplied by the owning game or camera plugin.
pub const SightLine = struct {
    origin: Vec2 = .{ .x = 0, .y = 0 },
    target: Vec2 = .{ .x = 0, .y = 0 },
    blocked_alpha: f32 = 0.25,
};

/// Registers occluder/fade components and a deterministic visibility update system.
pub const OcclusionFadePlugin = struct {
    /// Stable plugin identity.
    pub const id = "examples.plugins.occlusion_fade";

    /// Installs the headless spatial contract consumed by a material adapter.
    pub fn build(app: *engine.App) !void {
        _ = try app.registerComponent(Occluder);
        _ = try app.registerComponent(FadeState);
        try app.resources.insert(SightLine, .{});
        try app.addSystem(.{
            .name = "examples.occlusion_fade.update",
            .stage = .fixed_update,
            .reads = &.{ "camera.sight_line", "world.occluders" },
            .writes = &.{"render.material_alpha"},
            .run = updateFade,
        });
    }
};

/// Tests whether a finite line segment intersects the closed bounds of a rectangle.
pub fn segmentIntersectsBox(start: Vec2, end: Vec2, bounds: Occluder) bool {
    var min_t: f32 = 0;
    var max_t: f32 = 1;
    if (!clipAxis(start.x, end.x - start.x, bounds.min.x, bounds.max.x, &min_t, &max_t)) return false;
    if (!clipAxis(start.y, end.y - start.y, bounds.min.y, bounds.max.y, &min_t, &max_t)) return false;
    return max_t >= min_t;
}

fn clipAxis(origin: f32, delta: f32, lower: f32, upper: f32, min_t: *f32, max_t: *f32) bool {
    if (delta == 0) return origin >= lower and origin <= upper;
    const a = (lower - origin) / delta;
    const b = (upper - origin) / delta;
    min_t.* = @max(min_t.*, @min(a, b));
    max_t.* = @min(max_t.*, @max(a, b));
    return max_t.* >= min_t.*;
}

fn updateFade(ctx: *engine.SystemContext) !void {
    const sight = ctx.resources.get(SightLine) orelse return error.SightLineMissing;
    var query = try ctx.query(.{ .read = .{Occluder}, .write = .{FadeState} });
    defer query.deinit();
    while (query.next()) |row| {
        const box = row.read(Occluder).*;
        row.write(FadeState).alpha = if (segmentIntersectsBox(sight.origin, sight.target, box))
            sight.blocked_alpha
        else
            1.0;
    }
}

/// Demonstrates two occluders and the alpha values a renderer could consume.
pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    var app = engine.App.init(gpa.allocator(), .{ .fixed_dt = 1.0, .max_frames = 0 });
    defer app.deinit();
    try app.addPlugin(OcclusionFadePlugin);
    try app.initialize();
    const sight = app.resources.get(SightLine).?;
    sight.* = .{ .origin = .{ .x = 0, .y = 0 }, .target = .{ .x = 10, .y = 0 } };

    const wall = try app.world.spawn();
    try app.world.set(wall, Occluder, .{ .min = .{ .x = 4, .y = -1 }, .max = .{ .x = 5, .y = 1 } });
    try app.world.set(wall, FadeState, .{});
    const clear = try app.world.spawn();
    try app.world.set(clear, Occluder, .{ .min = .{ .x = 4, .y = 3 }, .max = .{ .x = 5, .y = 4 } });
    try app.world.set(clear, FadeState, .{});
    try app.tickFixed();
    std.debug.print("Occlusion fade material alpha: blocked={d:.2}, clear={d:.2}\n", .{
        app.world.get(wall, FadeState).?.alpha,
        app.world.get(clear, FadeState).?.alpha,
    });
}

test "occlusion fade tracks blockers and restores material alpha when sight clears" {
    var app = engine.App.init(std.testing.allocator, .{ .fixed_dt = 1.0, .max_frames = 0 });
    defer app.deinit();
    try app.addPlugin(OcclusionFadePlugin);
    try app.initialize();
    const sight = app.resources.get(SightLine).?;
    sight.* = .{ .origin = .{ .x = 0, .y = 0 }, .target = .{ .x = 10, .y = 0 }, .blocked_alpha = 0.3 };

    const blocker = try app.world.spawn();
    try app.world.set(blocker, Occluder, .{ .min = .{ .x = 4, .y = -1 }, .max = .{ .x = 6, .y = 1 } });
    try app.world.set(blocker, FadeState, .{});
    try app.tickFixed();
    try std.testing.expectApproxEqAbs(@as(f32, 0.3), app.world.get(blocker, FadeState).?.alpha, 0.0001);

    sight.target = .{ .x = 10, .y = 8 };
    try app.tickFixed();
    try std.testing.expectEqual(@as(f32, 1.0), app.world.get(blocker, FadeState).?.alpha);
}

test "segment and box intersection handles parallel and endpoint cases" {
    const box = Occluder{ .min = .{ .x = 2, .y = 2 }, .max = .{ .x = 4, .y = 4 } };
    try std.testing.expect(segmentIntersectsBox(.{ .x = 0, .y = 3 }, .{ .x = 6, .y = 3 }, box));
    try std.testing.expect(!segmentIntersectsBox(.{ .x = 0, .y = 1 }, .{ .x = 6, .y = 1 }, box));
    try std.testing.expect(segmentIntersectsBox(.{ .x = 0, .y = 0 }, .{ .x = 2, .y = 2 }, box));
}
