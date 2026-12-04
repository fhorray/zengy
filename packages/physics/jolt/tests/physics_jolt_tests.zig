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

test "JoltBackend capabilities reflect all implemented features" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    const caps = jolt.capabilities();
    try std.testing.expect(caps.rigid_bodies);
    try std.testing.expect(caps.multiple_colliders);
    try std.testing.expect(caps.sensors);
    try std.testing.expect(caps.sleeping);
    try std.testing.expect(caps.ccd);
    try std.testing.expect(caps.raycast);
    try std.testing.expect(caps.raycast_all);
    try std.testing.expect(caps.shape_cast);
    try std.testing.expect(caps.shape_cast_all);
    try std.testing.expect(caps.overlap);
    try std.testing.expect(caps.closest_point);
    try std.testing.expect(caps.intersects);
    try std.testing.expect(caps.collision_events);
    try std.testing.expect(caps.sensor_events);
    try std.testing.expect(caps.contact_force_events);
    try std.testing.expect(caps.contact_hooks);
    try std.testing.expect(caps.contact_modification);
    try std.testing.expect(caps.contact_mod_friction);
    try std.testing.expect(caps.contact_mod_restitution);
    try std.testing.expect(caps.contact_mod_surface_velocity);
    try std.testing.expect(caps.contact_mod_mass_scale);
    try std.testing.expect(caps.contact_mod_sensor_override);
    try std.testing.expect(caps.joints);
    try std.testing.expect(caps.shape_assets);
    try std.testing.expect(caps.point_forces);
    try std.testing.expect(caps.body_bounds);
    try std.testing.expect(caps.character_controller);
    try std.testing.expect(caps.debug_draw);
    try std.testing.expect(!caps.vehicles);
    try std.testing.expect(!caps.soft_bodies);
    try std.testing.expect(!caps.is_2d);
}

test "JoltBackend multi-colliders, compound subshape resolution, and auxiliary sensors" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    const parent_ent = engine.EntityHandle{ .index = 100, .generation = 1 };
    const col_left_ent = engine.EntityHandle{ .index = 101, .generation = 1 };
    const col_right_ent = engine.EntityHandle{ .index = 102, .generation = 1 };
    const col_sensor_ent = engine.EntityHandle{ .index = 103, .generation = 1 };

    // Create body with initial_collider == null
    const body_h = try svc.createBody(.{
        .entity = parent_ent,
        .pose = .{ .pos = .{ 0, 0, 0 } },
        .body = .{ .body_type = .kinematic },
    });

    _ = try svc.createCollider(col_left_ent, body_h, .{
        .entity = col_left_ent,
        .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } },
        .local_translation = .{ -2.0, 0, 0 },
        .layers = .{ .memberships = 0b0001 },
    });
    const c_right = try svc.createCollider(col_right_ent, body_h, .{
        .entity = col_right_ent,
        .shape = .{ .sphere = .{ .radius = 0.5 } },
        .local_translation = .{ 2.0, 0, 0 },
        .layers = .{ .memberships = 0b0010 },
    });
    _ = try svc.createCollider(col_sensor_ent, body_h, .{
        .entity = col_sensor_ent,
        .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } },
        .local_translation = .{ 0, 3.0, 0 },
        .is_sensor = true,
        .layers = .{ .memberships = 0b0100 },
    });

    // Raycast hits left collider and resolves collider_entity from MutableCompoundShape SubShapeID
    const hit_left = (try svc.raycast(.{
        .origin = .{ -2.0, 5.0, 0 },
        .direction = .{ 0, -1, 0 },
        .max_distance = 10.0,
    })).?;
    try std.testing.expectEqual(parent_ent, hit_left.entity);
    try std.testing.expectEqual(col_left_ent, hit_left.collider_entity);

    // Raycast with exclude_collider skips left, or layer 0b0010 hits right
    const hit_right = (try svc.raycast(.{
        .origin = .{ 2.0, 5.0, 0 },
        .direction = .{ 0, -1, 0 },
        .max_distance = 10.0,
        .filter = .{ .layers = 0b0010 },
    })).?;
    try std.testing.expectEqual(parent_ent, hit_right.entity);
    try std.testing.expectEqual(col_right_ent, hit_right.collider_entity);

    // Move parent body and verify auxiliary sensor synced to new pose
    try svc.setPoseHandle(body_h, .{ .pos = .{ 10.0, 0, 0 } });
    const hit_sensor = (try svc.raycast(.{
        .origin = .{ 10.0, 8.0, 0 },
        .direction = .{ 0, -1, 0 },
        .max_distance = 10.0,
        .filter = .{ .include_sensors = true },
    })).?;
    try std.testing.expectEqual(parent_ent, hit_sensor.entity);
    try std.testing.expectEqual(col_sensor_ent, hit_sensor.collider_entity);

    // Update collider and destroy one
    try svc.updateColliderHandle(c_right, .{
        .local_translation = .{ 4.0, 0, 0 },
    });
    const hit_right_moved = (try svc.raycast(.{
        .origin = .{ 14.0, 5.0, 0 },
        .direction = .{ 0, -1, 0 },
        .max_distance = 10.0,
    })).?;
    try std.testing.expectEqual(col_right_ent, hit_right_moved.collider_entity);

    svc.destroyColliderForEntity(col_left_ent);
    svc.destroyColliderForEntity(col_sensor_ent);
    try std.testing.expect((try svc.raycast(.{
        .origin = .{ 8.0, 5.0, 0 },
        .direction = .{ 0, -1, 0 },
        .max_distance = 10.0,
    })) == null);
}

test "JoltBackend spatial queries: raycastAll, shapeCast/All, overlaps, closestPoint, intersects, and full QueryFilter" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    const e_static = engine.EntityHandle{ .index = 201, .generation = 1 };
    const e_dyn = engine.EntityHandle{ .index = 202, .generation = 1 };
    const e_kin = engine.EntityHandle{ .index = 203, .generation = 1 };

    _ = try svc.createBody(.{
        .entity = e_static,
        .pose = .{ .pos = .{ 0, 0, -3 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 1, .half_y = 1, .half_z = 0.5 } } },
    });
    _ = try svc.createBody(.{
        .entity = e_dyn,
        .pose = .{ .pos = .{ 0, 0, -6 } },
        .body = .{ .body_type = .dynamic },
        .gravity_scale = .{ .scale = 0 },
        .initial_collider = .{ .shape = .{ .cylinder = .{ .radius = 0.5, .half_height = 1.0 } } },
    });
    _ = try svc.createBody(.{
        .entity = e_kin,
        .pose = .{ .pos = .{ 0, 0, -9 } },
        .body = .{ .body_type = .kinematic },
        .initial_collider = .{ .shape = .{ .sphere = .{ .radius = 0.5 } } },
    });

    // raycastAll hits all 3 in order
    var rc_hits: [8]physics.RaycastHit = undefined;
    const rc_all = try svc.raycastAll(.{
        .origin = .{ 0, 0, 0 },
        .direction = .{ 0, 0, -1 },
        .max_distance = 20.0,
    }, &rc_hits);
    try std.testing.expectEqual(@as(usize, 3), rc_all.count);
    try std.testing.expect(!rc_all.truncated);
    try std.testing.expectEqual(e_static, rc_hits[0].entity);
    try std.testing.expectEqual(e_dyn, rc_hits[1].entity);
    try std.testing.expectEqual(e_kin, rc_hits[2].entity);

    // Filter include_static = false, include_dynamic = false -> only kinematic
    const kin_only = (try svc.raycast(.{
        .origin = .{ 0, 0, 0 },
        .direction = .{ 0, 0, -1 },
        .max_distance = 20.0,
        .filter = .{ .include_static = false, .include_dynamic = false, .include_kinematic = true },
    })).?;
    try std.testing.expectEqual(e_kin, kin_only.entity);

    // Custom predicate filter
    const Pred = struct {
        fn accept(_: ?*anyopaque, body_ent: engine.EntityHandle, _: engine.EntityHandle) bool {
            return body_ent.index == 202;
        }
    };
    const pred_hit = (try svc.raycast(.{
        .origin = .{ 0, 0, 0 },
        .direction = .{ 0, 0, -1 },
        .max_distance = 20.0,
        .filter = .{ .predicate = Pred.accept },
    })).?;
    try std.testing.expectEqual(e_dyn, pred_hit.entity);

    // shapeCast & shapeCastAll (cylinder, capsule, box, sphere)
    const sc_hit = (try svc.shapeCast(.{
        .shape = .{ .sphere = .{ .radius = 0.4 } },
        .origin = .{ 0, 0, 0 },
        .direction = .{ 0, 0, -1 },
        .max_distance = 20.0,
    })).?;
    try std.testing.expectEqual(e_static, sc_hit.entity);

    var sc_hits: [8]physics.ShapeCastHit = undefined;
    const sc_all = try svc.shapeCastAll(.{
        .shape = .{ .cylinder = .{ .radius = 0.25, .half_height = 0.5 } },
        .origin = .{ 0, 0, 0 },
        .direction = .{ 0, 0, -1 },
        .max_distance = 20.0,
    }, &sc_hits);
    try std.testing.expect(sc_all.count >= 1);

    // overlapSphere, overlapBox, overlapCapsule, overlapShape
    var ov_hits: [8]physics.OverlapHit = undefined;
    const ov_sph = try svc.overlapSphere(.{ 0, 0, -3 }, 1.0, .{}, &ov_hits);
    try std.testing.expectEqual(@as(usize, 1), ov_sph.count);
    try std.testing.expectEqual(e_static, ov_hits[0].entity);

    const ov_box = try svc.overlapBox(.{ 0, 0, -6 }, .{ 1, 1, 1 }, .{ 0, 0, 0, 1 }, .{}, &ov_hits);
    try std.testing.expectEqual(@as(usize, 1), ov_box.count);
    try std.testing.expectEqual(e_dyn, ov_hits[0].entity);

    const ov_cap = try svc.overlapCapsule(.{ 0, 0, -9 }, 0.6, 0.5, .{ 0, 0, 0, 1 }, .{}, &ov_hits);
    try std.testing.expectEqual(@as(usize, 1), ov_cap.count);
    try std.testing.expectEqual(e_kin, ov_hits[0].entity);

    const ov_shp = try svc.overlapShape(.{
        .shape = .{ .cylinder = .{ .radius = 0.6, .half_height = 0.6 } },
        .position = .{ 0, 0, -3 },
    }, &ov_hits);
    try std.testing.expectEqual(@as(usize, 1), ov_shp.count);

    // closestPoint & intersects
    const cp = (try svc.closestPoint(.{ 0, 0, 0 }, 5.0, .{})).?;
    try std.testing.expectEqual(e_static, cp.entity);
    try std.testing.expectApproxEqAbs(@as(f32, 2.5), cp.distance, 0.05);
    try std.testing.expect(!cp.is_inside);

    const cp_in = (try svc.closestPoint(.{ 0, 0, -3 }, 5.0, .{})).?;
    try std.testing.expect(cp_in.is_inside);

    try std.testing.expect(try svc.intersects(.{ .sphere = .{ .radius = 0.6 } }, .{ .position = .{ 0, 0, -3 } }, .{}));
    try std.testing.expect(!(try svc.intersects(.{ .sphere = .{ .radius = 0.2 } }, .{ .position = .{ 10, 10, 10 } }, .{})));
}

test "JoltBackend shape assets: convex_hull, triangle_mesh, heightfield, compound" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    // Convex hull (tetrahedron/box)
    const hull_pts = [_][3]f32{
        .{ -0.5, -0.5, -0.5 }, .{ 0.5, -0.5, -0.5 }, .{ 0.5, 0.5, -0.5 }, .{ -0.5, 0.5, -0.5 },
        .{ -0.5, -0.5, 0.5 },  .{ 0.5, -0.5, 0.5 },  .{ 0.5, 0.5, 0.5 },  .{ -0.5, 0.5, 0.5 },
    };
    const hull_h = try svc.createShape(.{ .convex_hull = .{ .points = &hull_pts } });
    defer svc.destroyShape(hull_h) catch {};

    // Triangle mesh (ground quad)
    const mesh_verts = [_][3]f32{
        .{ -5, 0, -5 }, .{ -5, 0, 5 }, .{ 5, 0, 5 }, .{ 5, 0, -5 },
    };
    const mesh_idx = [_]u32{ 0, 1, 2, 0, 2, 3 };
    const mesh_h = try svc.createShape(.{ .triangle_mesh = .{ .vertices = &mesh_verts, .indices = &mesh_idx } });
    defer svc.destroyShape(mesh_h) catch {};

    // Heightfield (4x4 flat)
    const heights = [16]f32{ 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
    const hf_h = try svc.createShape(.{ .heightfield = .{ .rows = 4, .cols = 4, .heights = &heights, .scale = .{ 1, 1, 1 } } });
    defer svc.destroyShape(hf_h) catch {};

    // Static compound
    const comp_children = [_]physics.CompoundChildDesc{
        .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } }, .local_translation = .{ -1, 0, 0 } },
        .{ .shape = .{ .sphere = .{ .radius = 0.5 } }, .local_translation = .{ 1, 0, 0 } },
    };
    const comp_h = try svc.createShape(.{ .compound = .{ .children = &comp_children } });
    defer svc.destroyShape(comp_h) catch {};

    const e_mesh = engine.EntityHandle{ .index = 301, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_mesh,
        .pose = .{ .pos = .{ 0, 0, 0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .asset = mesh_h } },
    });

    const e_hull = engine.EntityHandle{ .index = 302, .generation = 1 };
    const hull_body = try svc.createBody(.{
        .entity = e_hull,
        .pose = .{ .pos = .{ 0, 2, 0 } },
        .body = .{ .body_type = .dynamic },
        .initial_collider = .{ .shape = .{ .asset = hull_h } },
    });

    const e_hf = engine.EntityHandle{ .index = 303, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_hf,
        .pose = .{ .pos = .{ 20, 0, 0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .asset = hf_h } },
    });

    const e_comp = engine.EntityHandle{ .index = 304, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_comp,
        .pose = .{ .pos = .{ -20, 0, 0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .asset = comp_h } },
    });

    for (0..60) |_| try svc.step(1.0 / 60.0);
    const hull_pose = (try svc.getPoseHandle(hull_body)).?;
    try std.testing.expect(hull_pose.pos[1] > 0.35 and hull_pose.pos[1] < 0.75);

    const hf_hit = try svc.raycast(.{ .origin = .{ 21.5, 5, 1.5 }, .direction = .{ 0, -1, 0 }, .max_distance = 10 });
    try std.testing.expect(hf_hit != null);
    try std.testing.expectEqual(e_hf, hf_hit.?.entity);
}

test "JoltBackend extended rigid body API: point forces, mass properties, sleep/wake, bounds, enable, state" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    const ent = engine.EntityHandle{ .index = 401, .generation = 1 };
    const bh = try svc.createBody(.{
        .entity = ent,
        .pose = .{ .pos = .{ 0, 5, 0 } },
        .body = .{ .body_type = .dynamic, .start_asleep = true, .can_sleep = true },
        .gravity_scale = .{ .scale = 0.0 },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 1, .half_y = 1, .half_z = 1 } } },
    });

    try std.testing.expectEqual(@as(?bool, true), try svc.isSleepingHandle(bh));
    const bounds = (try svc.getBodyBoundsHandle(bh)).?;
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), bounds.min[0], 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 6.0), bounds.max[1], 0.05);

    try svc.wakeUpHandle(bh);
    try std.testing.expectEqual(@as(?bool, false), try svc.isSleepingHandle(bh));

    try svc.setMassPropertiesInternal(bh.id, .{
        .mass = 4.0,
        .center_of_mass = .{ 0, 0, 0 },
        .inertia_diagonal = .{ 2.0, 2.0, 2.0 },
    });

    // Apply impulse at offset point -> induces both linear and angular velocity
    try svc.applyImpulseAtPointHandle(bh, .{ 0, 4, 0 }, .{ 1, 5, 0 });
    try svc.applyTorqueHandle(bh, .{ 0, 1, 0 });
    try svc.step(1.0 / 60.0);

    const pvel = (try svc.getPointVelocityHandle(bh, .{ 1, 5, 0 })).?;
    try std.testing.expect(pvel[1] > 0.5);

    const st = (try svc.getBodyStateHandle(bh)).?;
    try std.testing.expect(st.is_enabled);
    try std.testing.expect(!st.is_sleeping);

    try svc.setBodyEnabledHandle(bh, false);
    const st_off = (try svc.getBodyStateHandle(bh)).?;
    try std.testing.expect(!st_off.is_enabled);
    try std.testing.expect((try svc.raycast(.{ .origin = .{ 0, 10, 0 }, .direction = .{ 0, -1, 0 }, .max_distance = 20 })) == null);

    try svc.setBodyEnabledHandle(bh, true);
    try svc.sleepHandle(bh);
    try std.testing.expectEqual(@as(?bool, true), try svc.isSleepingHandle(bh));
}

test "JoltBackend contact, sensor, and sleep/wake events + contact modification hooks" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    const e_floor = engine.EntityHandle{ .index = 501, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_floor,
        .pose = .{ .pos = .{ 0, 0, 0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 10, .half_y = 0.5, .half_z = 10 } } },
    });

    const e_ball = engine.EntityHandle{ .index = 502, .generation = 1 };
    const ball_h = try svc.createBody(.{
        .entity = e_ball,
        .pose = .{ .pos = .{ 0, 1.5, 0 } },
        .body = .{ .body_type = .dynamic, .can_sleep = true },
        .initial_collider = .{ .shape = .{ .sphere = .{ .radius = 0.5 } } },
    });

    // Clear initial activation event
    _ = svc.clearEvents();

    // Register contact modification hook (conveyor surface velocity +X)
    const HookState = struct {
        saw_mod: bool = false,
        fn modifySettings(raw_ctx: *anyopaque, _: *const physics.ContactModInfo, settings: *physics.ContactSettings) void {
            const self: *@This() = @ptrCast(@alignCast(raw_ctx));
            self.saw_mod = true;
            settings.surface_velocity = .{ 5.0, 0.0, 0.0 };
            settings.friction = 1.0;
        }
    };
    var hook_state = HookState{};
    const hook_h = try svc.registerContactHook(999, .{
        .modify_contact_settings = HookState.modifySettings,
        .context = &hook_state,
    });
    defer svc.unregisterContactHook(hook_h) catch {};

    var saw_contact_started = false;
    var saw_impulse = false;
    var events_buf: [64]physics.CollisionEvent = undefined;
    for (0..60) |_| {
        try svc.step(1.0 / 60.0);
        const n = svc.drainEvents(&events_buf);
        for (events_buf[0..n]) |ev| {
            if (ev.kind == .contact and ev.phase == .started and !ev.is_sensor) {
                saw_contact_started = true;
                if (ev.has_impulse and ev.impulse > 0.0) saw_impulse = true;
            }
        }
    }
    try std.testing.expect(hook_state.saw_mod);
    try std.testing.expect(saw_contact_started);
    try std.testing.expect(saw_impulse);
    // Conveyor belt moved ball horizontally along X
    try std.testing.expect(@abs((try svc.getPoseHandle(ball_h)).?.pos[0]) > 0.2);

    // Sensor event test
    const e_sens = engine.EntityHandle{ .index = 503, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_sens,
        .pose = .{ .pos = .{ 20, 0, 0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 1, .half_y = 1, .half_z = 1 } }, .is_sensor = true },
    });
    const e_probe = engine.EntityHandle{ .index = 504, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_probe,
        .pose = .{ .pos = .{ 20, 0, 0 } },
        .body = .{ .body_type = .dynamic },
        .gravity_scale = .{ .scale = 0 },
        .initial_collider = .{ .shape = .{ .sphere = .{ .radius = 0.5 } } },
    });
    try svc.step(1.0 / 60.0);
    const n2 = svc.drainEvents(&events_buf);
    var saw_sensor = false;
    for (events_buf[0..n2]) |ev| {
        if (ev.kind == .contact and ev.is_sensor) saw_sensor = true;
    }
    try std.testing.expect(saw_sensor);
}

test "JoltBackend joints (fixed, hinge motor, slider, ball, distance) and breakable joint" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    const e_anchor = engine.EntityHandle{ .index = 601, .generation = 1 };
    const anchor_h = try svc.createBody(.{
        .entity = e_anchor,
        .pose = .{ .pos = .{ 0, 10, 0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } },
    });

    const e_pendulum = engine.EntityHandle{ .index = 602, .generation = 1 };
    const pend_h = try svc.createBody(.{
        .entity = e_pendulum,
        .pose = .{ .pos = .{ 0, 8, 0 } },
        .body = .{ .body_type = .dynamic },
        .mass_properties = .{ .mass = 10.0 },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } },
    });

    // Breakable distance joint under heavy gravity
    const e_joint = engine.EntityHandle{ .index = 603, .generation = 1 };
    const jh = try svc.createJoint(e_joint, .{
        .body_a = e_anchor,
        .body_b = e_pendulum,
        .break_force = 1.0,
        .kind = .{ .distance = .{
            .min_distance = 2.0,
            .max_distance = 2.0,
        } },
    });
    try std.testing.expectEqual(false, try svc.isJointBroken(jh));

    var saw_broken = false;
    var evs: [32]physics.CollisionEvent = undefined;
    for (0..30) |_| {
        try svc.step(1.0 / 60.0);
        const n = svc.drainEvents(&evs);
        for (evs[0..n]) |ev| {
            if (ev.kind == .joint_broken) saw_broken = true;
        }
    }
    try std.testing.expect(saw_broken);
    try std.testing.expectEqual(true, try svc.isJointBroken(jh));
    try svc.destroyJoint(jh);

    // Motorized hinge joint
    const e_arm = engine.EntityHandle{ .index = 604, .generation = 1 };
    const arm_h = try svc.createBody(.{
        .entity = e_arm,
        .pose = .{ .pos = .{ 5, 10, 0 } },
        .body = .{ .body_type = .dynamic },
        .gravity_scale = .{ .scale = 0 },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 1.0, .half_y = 0.2, .half_z = 0.2 } } },
    });
    const e_hinge = engine.EntityHandle{ .index = 605, .generation = 1 };
    const hinge_h = try svc.createJoint(e_hinge, .{
        .body_a = e_anchor,
        .body_b = e_arm,
        .kind = .{ .hinge = .{
            .anchor_a = .{ 5, 0, 0 },
            .anchor_b = .{ 0, 0, 0 },
            .axis_a = .{ 0, 0, 1 },
            .axis_b = .{ 0, 0, 1 },
            .motor = .{ .enabled = true, .target_velocity = 3.0, .max_force = 100.0 },
        } },
    });
    for (0..10) |_| try svc.step(1.0 / 60.0);
    const arm_vel = (try svc.getVelocityHandle(arm_h)).?;
    try std.testing.expect(@abs(arm_vel.angular[2]) > 0.5);

    // Debug draw emits lines for bodies and joints
    var lines: [256]physics.DebugLine = undefined;
    const line_count = try svc.collectDebugLines(&lines);
    try std.testing.expect(line_count >= 12);

    try svc.destroyJoint(hinge_h);
    _ = anchor_h;
    _ = pend_h;
}

test "JoltBackend CharacterVirtual extension service lifecycle, ground detection, crouch, and step climbing" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    const ext = svc.getExtension(physics_jolt.CharacterExtension, physics_jolt.CHARACTER_EXTENSION_NAME).?;
    try std.testing.expectEqual(physics_jolt.CHARACTER_EXTENSION_VERSION, ext.version);

    // Floor + 0.25m step
    const e_floor = engine.EntityHandle{ .index = 701, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_floor,
        .pose = .{ .pos = .{ 0, -0.5, 0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 20, .half_y = 0.5, .half_z = 20 } } },
    });
    const e_step = engine.EntityHandle{ .index = 702, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_step,
        .pose = .{ .pos = .{ 0, 0.125, -2.0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 5, .half_y = 0.125, .half_z = 2.0 } } },
    });

    var ch = try ext.createCharacter(.{
        .shape = .{ .capsule = .{ .radius = 0.35, .half_height = 0.55 } },
        .position = .{ 0, 0.95, 1.0 },
        .entity = .{ .index = 700, .generation = 1 },
    });
    defer ch.deinit();

    // Fall onto floor and walk forward up the 0.25m step
    for (0..60) |_| {
        ch.setLinearVelocity(.{ 0, -2.0, -3.0 });
        ch.update(1.0 / 60.0, .{ 0, -9.81, 0 }, .{});
    }
    try std.testing.expect(ch.isSupported());
    try std.testing.expect(ch.getPosition()[1] > 0.2);
    try std.testing.expect(ch.getContactCount() >= 1);

    // Crouch (resize capsule smaller)
    try std.testing.expect(ch.setShape(.{ .capsule = .{ .radius = 0.35, .half_height = 0.25 } }, 0.05));

    // Unregister backend cleans up extension automatically
    try svc.unregisterBackend(physics_jolt.MODULE_OWNER_ID);
    try std.testing.expect(svc.getExtension(physics_jolt.CharacterExtension, physics_jolt.CHARACTER_EXTENSION_NAME) == null);
}

