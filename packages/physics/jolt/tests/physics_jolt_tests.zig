const std = @import("std");
const engine = @import("engine");
const physics = @import("physics");
const physics_jolt = @import("physics_jolt");

test "JoltBackend simulates gravity and floor collision" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);
    try std.testing.expect(svc.hasBackend());

    const floor_ent = engine.EntityHandle{ .index = 1, .generation = 1 };
    const floor_id = try svc.createBody(.{
        .entity = floor_ent,
        .pose = .{ .pos = .{ 0.0, 0.0, 0.0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 10.0, .half_y = 0.5, .half_z = 10.0 } } },
    });
    defer svc.destroyBody(floor_id);

    const box_ent = engine.EntityHandle{ .index = 2, .generation = 1 };
    const box_id = try svc.createBody(.{
        .entity = box_ent,
        .pose = .{ .pos = .{ 0.0, 3.0, 0.0 } },
        .body = .{ .body_type = .dynamic },
        .mass_properties = .{ .mass = 1.0 },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } },
    });
    defer svc.destroyBody(box_id);

    var i: usize = 0;
    while (i < 120) : (i += 1) {
        try svc.step(1.0 / 60.0);
    }

    const t = svc.getBodyPose(box_id).?;
    try std.testing.expect(t.pos[1] < 1.2);
    try std.testing.expect(t.pos[1] > 0.85);
}

test "JoltBackend raycast hits static floor and returns entity handle" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    const floor_ent = engine.EntityHandle{ .index = 77, .generation = 3 };
    const floor_id = try svc.createBody(.{
        .entity = floor_ent,
        .pose = .{ .pos = .{ 0.0, 0.0, 0.0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 5.0, .half_y = 0.5, .half_z = 5.0 } } },
    });
    defer svc.destroyBody(floor_id);

    const hit = try svc.raycast(.{
        .origin = .{ 0.0, 5.0, 0.0 },
        .direction = .{ 0.0, -1.0, 0.0 },
        .max_distance = 10.0,
    });
    try std.testing.expect(hit != null);
    try std.testing.expectEqual(floor_ent.index, hit.?.entity.index);
    try std.testing.expectEqual(floor_ent.generation, hit.?.entity.generation);
    try std.testing.expectApproxEqAbs(@as(f32, 4.5), hit.?.distance, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), hit.?.normal[1], 0.05);
}

test "JoltBackend applyImpulse launches body upward" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    const sphere_ent = engine.EntityHandle{ .index = 10, .generation = 1 };
    const sphere_id = try svc.createBody(.{
        .entity = sphere_ent,
        .pose = .{ .pos = .{ 0.0, 1.0, 0.0 } },
        .body = .{ .body_type = .dynamic },
        .mass_properties = .{ .mass = 1.0 },
        .initial_collider = .{ .shape = .{ .sphere = .{ .radius = 0.5 } } },
    });
    defer svc.destroyBody(sphere_id);

    try svc.applyImpulse(sphere_id, .{ 0.0, 10.0, 0.0 }, .{ 0.0, 0.0, 0.0 });
    try svc.step(1.0 / 60.0);

    const vel = svc.getBodyVelocity(sphere_id).?;
    try std.testing.expect(vel.linear[1] > 5.0);
}

test "official.physics.jolt module attaches to App and steps in fixed_update" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();

    try app.registerModule(physics.module());
    try app.registerModule(physics_jolt.module());
    try app.initialize();

    const svc = app.resources.get(physics.PhysicsService).?;
    try std.testing.expect(svc.hasBackend());

    try app.tick(1.0 / 60.0);
    try std.testing.expect(svc.step_count >= 1);
}

test "JoltBackend honors raycast filters (exclude_entity, layers, include_sensors) and gravity_scale" {
    var jolt = try physics_jolt.JoltBackend.initWithConfig(.{});
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    const e_sensor = engine.EntityHandle{ .index = 1, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_sensor,
        .pose = .{ .pos = .{ 0, 0, -2 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{
            .shape = .{ .box = .{ .half_x = 1, .half_y = 1, .half_z = 0.5 } },
            .is_sensor = true,
            .layers = .{ .memberships = 1 },
        },
    });

    const e_wall = engine.EntityHandle{ .index = 2, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_wall,
        .pose = .{ .pos = .{ 0, 0, -5 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{
            .shape = .{ .box = .{ .half_x = 1, .half_y = 1, .half_z = 0.5 } },
            .layers = .{ .memberships = 2 },
        },
    });

    // Default raycast skips sensor and hits wall.
    const hit_wall = try svc.raycast(.{
        .origin = .{ 0, 0, 0 },
        .direction = .{ 0, 0, -1 },
        .max_distance = 10.0,
    });
    try std.testing.expect(hit_wall != null);
    try std.testing.expectEqual(e_wall, hit_wall.?.entity);

    // include_sensors = true hits sensor first.
    const hit_sensor = try svc.raycast(.{
        .origin = .{ 0, 0, 0 },
        .direction = .{ 0, 0, -1 },
        .max_distance = 10.0,
        .filter = .{ .include_sensors = true },
    });
    try std.testing.expect(hit_sensor != null);
    try std.testing.expectEqual(e_sensor, hit_sensor.?.entity);

    // exclude_entity skips e_wall when targeting layer 2 -> miss.
    const miss = try svc.raycast(.{
        .origin = .{ 0, 0, 0 },
        .direction = .{ 0, 0, -1 },
        .max_distance = 10.0,
        .filter = .{ .exclude_entity = e_wall, .layers = 2 },
    });
    try std.testing.expect(miss == null);

    // Zero gravity_scale body stays at y = 5.0 after stepping.
    const e_float = engine.EntityHandle{ .index = 3, .generation = 1 };
    const float_id = try svc.createBody(.{
        .entity = e_float,
        .pose = .{ .pos = .{ 0, 5, 0 } },
        .body = .{ .body_type = .dynamic },
        .gravity_scale = .{ .scale = 0.0 },
        .initial_collider = .{ .shape = .{ .sphere = .{ .radius = 0.5 } } },
    });
    try svc.step(1.0 / 60.0);
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), svc.getBodyPose(float_id).?.pos[1], 0.001);
}
