//! Entrypoint running all headless physics test scenes under `examples/physics/`
//! and validating that all 6 JSON scene definitions parse, spawn, and step cleanly.

const std = @import("std");
const engine = @import("engine");
const physics = @import("physics");
const free_fall = @import("free_fall.zig");
const explosion_plugin = @import("explosion_plugin.zig");
const spatial_queries = @import("spatial_queries.zig");
const kinematic_and_sensors = @import("kinematic_and_sensors.zig");
const force_fields_and_locks = @import("force_fields_and_locks.zig");
const scene_loader = @import("helpers/scene_loader.zig");
const ReferenceBackend = @import("helpers/reference_backend.zig").ReferenceBackend;

/// Verifies every JSON scene under `examples/physics/scenes/` parses, spawns, steps, and despawns cleanly.
pub fn verifyAllJsonScenes(allocator: std.mem.Allocator) !void {
    var backend = ReferenceBackend.init(allocator);
    defer backend.deinit();

    var app = engine.App.init(allocator, .{ .fixed_dt = 1.0 / 60.0 });
    defer app.deinit();
    try app.registerModule(physics.module());
    try app.initialize();

    const svc = app.resources.get(physics.PhysicsService).?;
    try svc.registerBackend(5009, ReferenceBackend.vtable(), &backend);
    defer svc.unregisterBackend(5009) catch {};

    var spawned: std.ArrayList(scene_loader.SpawnedEntity) = .empty;
    defer spawned.deinit(allocator);

    for (0..scene_loader.SCENE_FILES.len) |idx| {
        const parsed = try scene_loader.parseScene(allocator, idx);
        defer parsed.deinit();
        try scene_loader.spawnPhysicsBodies(allocator, &app.world, parsed.value, &spawned);
        try std.testing.expect(spawned.items.len >= 3);

        var t: usize = 0;
        while (t < 15) : (t += 1) {
            try app.tick(1.0 / 60.0);
        }
        scene_loader.despawnAll(&app.world, &spawned);
        try app.tickFixed(); // Verify orphan body/collider reaping between scenes.
        try std.testing.expectEqual(@as(usize, 0), svc.live_bodies.count());
    }
}

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();

    try free_fall.run(allocator);
    try explosion_plugin.run(allocator);
    try spatial_queries.run(allocator);
    try kinematic_and_sensors.run(allocator);
    try force_fields_and_locks.run(allocator);
    try verifyAllJsonScenes(allocator);

    std.debug.print(
        "physics-scenes: 5 headless suites + {d} JSON scenes passed\n",
        .{scene_loader.SCENE_FILES.len},
    );
}

test "json_scenes: all 6 JSON scenes load, simulate, and reap cleanly on swap" {
    try verifyAllJsonScenes(std.testing.allocator);
}

comptime {
    _ = free_fall;
    _ = explosion_plugin;
    _ = spatial_queries;
    _ = kinematic_and_sensors;
    _ = force_fields_and_locks;
}
