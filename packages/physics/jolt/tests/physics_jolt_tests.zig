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
    defer svc.destroyBodyHandle(floor_id) catch {};

    const box_ent = engine.EntityHandle{ .index = 2, .generation = 1 };
    const box_id = try svc.createBody(.{
        .entity = box_ent,
        .pose = .{ .pos = .{ 0.0, 3.0, 0.0 } },
        .body = .{ .body_type = .dynamic },
        .mass_properties = .{ .mass = 1.0 },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } },
    });
    defer svc.destroyBodyHandle(box_id) catch {};

    var i: usize = 0;
    while (i < 120) : (i += 1) {
        try svc.step(1.0 / 60.0);
    }

    const t = (try svc.getPoseHandle(box_id)).?;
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
    defer svc.destroyBodyHandle(floor_id) catch {};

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
    defer svc.destroyBodyHandle(sphere_id) catch {};

    try svc.applyImpulseHandle(sphere_id, .{ 0.0, 10.0, 0.0 }, .{ 0.0, 0.0, 0.0 });
    try svc.step(1.0 / 60.0);

    const vel = (try svc.getVelocityHandle(sphere_id)).?;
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
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), (try svc.getPoseHandle(float_id)).?.pos[1], 0.001);
}

test "JoltBackend static -> dynamic transition, CollisionLayers contact filtering, and MoveKinematic" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    // P0-01: Static body transitions to Dynamic and falls under gravity cleanly.
    const e_trans = engine.EntityHandle{ .index = 20, .generation = 1 };
    const h_trans = try svc.createBody(.{
        .entity = e_trans,
        .pose = .{ .pos = .{ 0, 10, 0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } },
    });
    try svc.updateBodyInternal(h_trans.id, .{
        .body_type = .dynamic,
        .linear_damping = 0.0,
        .angular_damping = 0.05,
        .mass_properties = .{ .mass = 2.0 },
        .gravity_scale = 1.0,
        .locked_axes = .{},
        .can_sleep = true,
        .ccd = false,
    });
    for (0..30) |_| try svc.step(1.0 / 60.0);
    try std.testing.expect((try svc.getPoseHandle(h_trans)).?.pos[1] < 9.5);

    // P1-15: CollisionLayers contact filtering (ghost passes through floor with disjoint layers).
    const e_floor = engine.EntityHandle{ .index = 21, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_floor,
        .pose = .{ .pos = .{ 10, 0, 0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{
            .shape = .{ .box = .{ .half_x = 5, .half_y = 0.5, .half_z = 5 } },
            .layers = .{ .memberships = 0b0001, .filters = 0b0001 },
        },
    });
    const e_ghost = engine.EntityHandle{ .index = 22, .generation = 1 };
    const h_ghost = try svc.createBody(.{
        .entity = e_ghost,
        .pose = .{ .pos = .{ 10, 1.5, 0 } },
        .body = .{ .body_type = .dynamic },
        .mass_properties = .{ .mass = 1.0 },
        .initial_collider = .{
            .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } },
            .layers = .{ .memberships = 0b0010, .filters = 0b0010 },
        },
    });
    for (0..90) |_| try svc.step(1.0 / 60.0);
    try std.testing.expect((try svc.getPoseHandle(h_ghost)).?.pos[1] < -0.5);

    // P1-17: MoveKinematic pushes kinematic body smoothly.
    const e_kin = engine.EntityHandle{ .index = 23, .generation = 1 };
    const h_kin = try svc.createBody(.{
        .entity = e_kin,
        .pose = .{ .pos = .{ 20, 0, 0 } },
        .body = .{ .body_type = .kinematic },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 1, .half_y = 0.5, .half_z = 1 } } },
    });
    try svc.setKinematicTargetInternal(h_kin.id, .{ .pos = .{ 20, 2.0, 0 } }, 1.0 / 60.0);
    try svc.step(1.0 / 60.0);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), (try svc.getPoseHandle(h_kin)).?.pos[1], 0.05);
}

test "JoltBackend ECS integration: KinematicMode, lock_rotation persistence, CCD on creation, and Collider local offset" {
    const LocalTransform3D = physics.LocalTransform3D;

    var app = engine.App.init(std.testing.allocator, .{ .fixed_dt = 1.0 / 60.0 });
    defer app.deinit();
    try app.registerModule(physics.module());
    try app.registerModule(physics_jolt.module());
    try app.initialize();

    const svc = app.resources.get(physics.PhysicsService).?;

    // P1-06: Collider local_translation offset shifts shape in Jolt.
    const offset_ent = try app.world.spawn();
    try app.world.set(offset_ent, LocalTransform3D, .{ .translation = .{ 0, 0, 0 } });
    try app.world.set(offset_ent, physics.RigidBody, .{ .body_type = .static });
    try app.world.set(offset_ent, physics.Collider, .{
        .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } },
        .local_translation = .{ 4.0, 0.0, 0.0 },
    });

    // P1-03: Kinematic position_based with Velocity{0} component still moves via MoveKinematic.
    const kin_ent = try app.world.spawn();
    try app.world.set(kin_ent, LocalTransform3D, .{ .translation = .{ 10, 0, 0 } });
    try app.world.set(kin_ent, physics.RigidBody, .{ .body_type = .kinematic, .kinematic_mode = .position_based });
    try app.world.set(kin_ent, physics.Collider, .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } });
    try app.world.set(kin_ent, physics.Velocity, .{});

    // P1-04: lock_rotation = true persists after MassProperties update.
    const lock_ent = try app.world.spawn();
    try app.world.set(lock_ent, LocalTransform3D, .{ .translation = .{ 20, 5, 0 } });
    try app.world.set(lock_ent, physics.RigidBody, .{ .body_type = .dynamic, .lock_rotation = true });
    try app.world.set(lock_ent, physics.Collider, .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } });
    try app.world.set(lock_ent, physics.GravityScale, .{ .scale = 0.0 });

    // P1-05: CCD enabled from creation prevents tunneling through thin static wall.
    const wall_ent = try app.world.spawn();
    try app.world.set(wall_ent, LocalTransform3D, .{ .translation = .{ 30, 0, 0 } });
    try app.world.set(wall_ent, physics.RigidBody, .{ .body_type = .static });
    try app.world.set(wall_ent, physics.Collider, .{ .shape = .{ .box = .{ .half_x = 5.0, .half_y = 5.0, .half_z = 0.05 } } });

    const bullet_ent = try app.world.spawn();
    try app.world.set(bullet_ent, LocalTransform3D, .{ .translation = .{ 30, 0, 1.0 } });
    try app.world.set(bullet_ent, physics.RigidBody, .{ .body_type = .dynamic });
    try app.world.set(bullet_ent, physics.Collider, .{ .shape = .{ .sphere = .{ .radius = 0.2 } } });
    try app.world.set(bullet_ent, physics.GravityScale, .{ .scale = 0.0 });
    try app.world.set(bullet_ent, physics.Ccd, .{ .enabled = true });
    try app.world.set(bullet_ent, physics.Velocity, .{ .linear = .{ 0, 0, -200.0 } });

    try app.tickFixed();

    // Verify local offset hit at x = 4.0 and miss at x = 0.0.
    const hit_offset = try svc.raycast(.{ .origin = .{ 4.0, 5.0, 0.0 }, .direction = .{ 0, -1, 0 }, .max_distance = 10.0 });
    try std.testing.expect(hit_offset != null);
    try std.testing.expectEqual(offset_ent, hit_offset.?.entity);
    const miss_origin = try svc.raycast(.{ .origin = .{ 0.0, 5.0, 0.0 }, .direction = .{ 0, -1, 0 }, .max_distance = 10.0 });
    try std.testing.expect(miss_origin == null);

    // Verify CCD stopped bullet in front of or at wall (z > -0.5) instead of tunneling to z = -2.33.
    const bullet_z = app.world.getConst(bullet_ent, LocalTransform3D).?.translation[2];
    try std.testing.expect(bullet_z > -0.5);

    // Move kinematic entity and step: MoveKinematic sets velocity cleanly without Velocity{0} overwrite.
    try app.world.set(kin_ent, LocalTransform3D, .{ .translation = .{ 10, 1.0, 0 } });
    try app.tickFixed();
    const kin_vel = svc.getBodyVelocityInternal(svc.bodyIdFor(kin_ent).?).?;
    try std.testing.expect(kin_vel.linear[1] > 10.0);

    // Update MassProperties on lock_ent and apply angular impulse: rotation stays locked!
    try app.world.set(lock_ent, physics.MassProperties, .{ .mass = 3.0 });
    try app.tickFixed();
    try svc.applyImpulseInternal(svc.bodyIdFor(lock_ent).?, .{ 0, 0, 0 }, .{ 10, 10, 10 });
    try app.tickFixed();
    const rot = app.world.getConst(lock_ent, LocalTransform3D).?.rotation;
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), rot[3], 1e-4);
}
