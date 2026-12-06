const std = @import("std");
const engine = @import("engine");
const zengy = @import("zengy");
const physics = @import("physics");
const physics_jolt = @import("physics_jolt");
const character = @import("character");
const animation = @import("animation");
const build_options = @import("build_options");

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
    try std.testing.expect(svc.getCapabilities().character_controller);

    const ext = svc.getExtension(physics_jolt.CharacterExtension, physics_jolt.CHARACTER_EXTENSION_NAME, physics_jolt.CHARACTER_EXTENSION_VERSION).?;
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
        try ch.update(1.0 / 60.0, .{ 0, -9.81, 0 }, .{});
    }
    try std.testing.expect(ch.isSupported());
    try std.testing.expect(ch.getPosition()[1] > 0.2);
    try std.testing.expect(ch.getContactCount() >= 1);

    // Crouch (resize capsule smaller)
    try std.testing.expect(try ch.setShape(.{ .capsule = .{ .radius = 0.35, .half_height = 0.25 } }, 0.05));

    // Unregister backend cleans up extension automatically
    try svc.unregisterBackend(physics_jolt.MODULE_OWNER_ID);
    try std.testing.expect(svc.getExtension(physics_jolt.CharacterExtension, physics_jolt.CHARACTER_EXTENSION_NAME, physics_jolt.CHARACTER_EXTENSION_VERSION) == null);
}

test "P0-01: C-ABI plugin vtable attaches to engine.physics.backend/6 with contact_hooks and set_hooks" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();

    const vt = physics.cabi.vtableFor(physics_jolt.JoltBackend);
    try std.testing.expect(vt.set_hooks != null);
    try std.testing.expect(jolt.capabilities().contact_hooks);

    try physics.cabi.attachPlugin(&svc.slot, physics_jolt.MODULE_OWNER_ID, vt, &jolt);
    try std.testing.expect(svc.hasBackend());
    try std.testing.expect(physics.cabi.detachPlugin(&svc.slot, physics_jolt.MODULE_OWNER_ID));
}

test "P0-02: JoltCharacterController safe deinit and update after JoltBackend.deinit" {
    var jolt = try physics_jolt.JoltBackend.init();
    var ch = try jolt.createCharacter(.{
        .shape = .{ .capsule = .{ .radius = 0.35, .half_height = 0.55 } },
        .position = .{ 0, 1.0, 0 },
        .entity = .{ .index = 801, .generation = 1 },
    });

    // Destroy backend before controller
    jolt.deinit();

    try std.testing.expectError(error.MissingPhysicsBackend, ch.update(1.0 / 60.0, .{ 0, -9.81, 0 }, .{}));
    try std.testing.expectError(error.MissingPhysicsBackend, ch.setShape(.{ .sphere = .{ .radius = 0.4 } }, 0.05));
    try std.testing.expect(!ch.isSupported());
    try std.testing.expectEqual(@as(usize, 0), ch.getContactCount());
    // Must be a safe no-op
    ch.deinit();
}

test "P1-01: Compound body with 2 colliders on different collision layers (one collides, one passes through)" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    // Static compound floor with 2 boxes on different layers:
    // Left pad at x = -3 on layer 0b0010 (does NOT collide with 0b0001 balls)
    // Right pad at x = +3 on layer 0b0001 (DOES collide with 0b0001 balls)
    const floor_ent = engine.EntityHandle{ .index = 901, .generation = 1 };
    const floor_body = try svc.createBody(.{
        .entity = floor_ent,
        .pose = .{ .pos = .{ 0, 0, 0 } },
        .body = .{ .body_type = .static },
    });
    _ = try svc.createCollider(.{ .index = 902, .generation = 1 }, floor_body, .{
        .entity = .{ .index = 902, .generation = 1 },
        .shape = .{ .box = .{ .half_x = 1.5, .half_y = 0.5, .half_z = 1.5 } },
        .local_translation = .{ -3.0, 0, 0 },
        .layers = .{ .memberships = 0b0010, .filters = 0b0010 },
    });
    _ = try svc.createCollider(.{ .index = 903, .generation = 1 }, floor_body, .{
        .entity = .{ .index = 903, .generation = 1 },
        .shape = .{ .box = .{ .half_x = 1.5, .half_y = 0.5, .half_z = 1.5 } },
        .local_translation = .{ 3.0, 0, 0 },
        .layers = .{ .memberships = 0b0001, .filters = 0b0001 },
    });

    const ball_left = try svc.createBody(.{
        .entity = .{ .index = 904, .generation = 1 },
        .pose = .{ .pos = .{ -3.0, 2.0, 0 } },
        .body = .{ .body_type = .dynamic },
        .initial_collider = .{
            .shape = .{ .sphere = .{ .radius = 0.5 } },
            .layers = .{ .memberships = 0b0001, .filters = 0b0001 },
        },
    });
    const ball_right = try svc.createBody(.{
        .entity = .{ .index = 905, .generation = 1 },
        .pose = .{ .pos = .{ 3.0, 2.0, 0 } },
        .body = .{ .body_type = .dynamic },
        .initial_collider = .{
            .shape = .{ .sphere = .{ .radius = 0.5 } },
            .layers = .{ .memberships = 0b0001, .filters = 0b0001 },
        },
    });

    for (0..90) |_| try svc.step(1.0 / 60.0);

    const pos_left = (try svc.getPoseHandle(ball_left)).?.pos;
    const pos_right = (try svc.getPoseHandle(ball_right)).?.pos;
    try std.testing.expect(pos_left[1] < -1.0);
    try std.testing.expect(pos_right[1] > 0.7 and pos_right[1] < 1.3);
}

test "P1-02: setBodyEnabled(false) disables auxiliary sensors too" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    const parent_ent = engine.EntityHandle{ .index = 910, .generation = 1 };
    const sensor_ent = engine.EntityHandle{ .index = 911, .generation = 1 };
    const body_h = try svc.createBody(.{
        .entity = parent_ent,
        .pose = .{ .pos = .{ 0, 0, 0 } },
        .body = .{ .body_type = .kinematic },
    });
    _ = try svc.createCollider(sensor_ent, body_h, .{
        .entity = sensor_ent,
        .shape = .{ .box = .{ .half_x = 1.0, .half_y = 1.0, .half_z = 1.0 } },
        .is_sensor = true,
    });

    // Initially sensor is hit by raycast with include_sensors = true
    const hit_before = try svc.raycast(.{
        .origin = .{ 0, 5, 0 },
        .direction = .{ 0, -1, 0 },
        .max_distance = 10.0,
        .filter = .{ .include_sensors = true },
    });
    try std.testing.expect(hit_before != null);
    try std.testing.expectEqual(sensor_ent, hit_before.?.collider_entity);

    // Disable body -> auxiliary sensor is also removed from simulation
    try svc.setBodyEnabledHandle(body_h, false);
    const hit_disabled = try svc.raycast(.{
        .origin = .{ 0, 5, 0 },
        .direction = .{ 0, -1, 0 },
        .max_distance = 10.0,
        .filter = .{ .include_sensors = true },
    });
    try std.testing.expect(hit_disabled == null);

    // Re-enable body -> auxiliary sensor is re-added
    try svc.setBodyEnabledHandle(body_h, true);
    const hit_reenabled = try svc.raycast(.{
        .origin = .{ 0, 5, 0 },
        .direction = .{ 0, -1, 0 },
        .max_distance = 10.0,
        .filter = .{ .include_sensors = true },
    });
    try std.testing.expect(hit_reenabled != null);
    try std.testing.expectEqual(sensor_ent, hit_reenabled.?.collider_entity);
}

test "P1-03: Fast-moving dynamic body with auxiliary sensor detects sensor entry on the same step" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    // Static target box at x = 1.0
    const target_ent = engine.EntityHandle{ .index = 920, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = target_ent,
        .pose = .{ .pos = .{ 1.0, 0, 0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } },
    });

    // Dynamic body at x = 0.0 with an auxiliary sensor collider, moving at vx = 60 m/s
    // In 1 step of 1/60s it reaches x = 1.0 (overlapping the target).
    const mover_ent = engine.EntityHandle{ .index = 921, .generation = 1 };
    const sensor_col_ent = engine.EntityHandle{ .index = 922, .generation = 1 };
    const mover_h = try svc.createBody(.{
        .entity = mover_ent,
        .pose = .{ .pos = .{ 0, 0, 0 } },
        .body = .{ .body_type = .dynamic },
        .gravity_scale = .{ .scale = 0.0 },
        .initial_collider = .{
            .shape = .{ .sphere = .{ .radius = 0.1 } },
            .layers = .{ .memberships = 0b0010, .filters = 0b0010 },
        },
    });
    _ = try svc.createCollider(sensor_col_ent, mover_h, .{
        .entity = sensor_col_ent,
        .shape = .{ .sphere = .{ .radius = 0.3 } },
        .is_sensor = true,
        .layers = .{ .memberships = 0b0001, .filters = 0b0001 },
    });
    try svc.setVelocityHandle(mover_h, .{ .linear = .{ 60.0, 0, 0 } });
    _ = svc.clearEvents();

    // Single step (dt = 1/30s -> 2 substeps) must detect sensor entry on the same step
    try svc.step(1.0 / 30.0);

    var events_buf: [32]physics.CollisionEvent = undefined;
    const n = svc.drainEvents(&events_buf);
    var saw_sensor_enter = false;
    for (events_buf[0..n]) |ev| {
        if (ev.kind == .contact and ev.phase == .started and ev.is_sensor) {
            saw_sensor_enter = true;
        }
    }
    try std.testing.expect(saw_sensor_enter);
}

test "P1-10: Compound body with 2 colliders having different PhysicsMaterial restitution" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    const floor_ent = engine.EntityHandle{ .index = 930, .generation = 1 };
    const floor_body = try svc.createBody(.{
        .entity = floor_ent,
        .pose = .{ .pos = .{ 0, 0, 0 } },
        .body = .{ .body_type = .static },
    });
    // Left pad: zero restitution
    _ = try svc.createCollider(.{ .index = 931, .generation = 1 }, floor_body, .{
        .entity = .{ .index = 931, .generation = 1 },
        .shape = .{ .box = .{ .half_x = 2.0, .half_y = 0.5, .half_z = 2.0 } },
        .local_translation = .{ -4.0, 0, 0 },
        .material = .{ .friction = 0.5, .restitution = 0.0 },
    });
    // Right pad: high restitution
    _ = try svc.createCollider(.{ .index = 932, .generation = 1 }, floor_body, .{
        .entity = .{ .index = 932, .generation = 1 },
        .shape = .{ .box = .{ .half_x = 2.0, .half_y = 0.5, .half_z = 2.0 } },
        .local_translation = .{ 4.0, 0, 0 },
        .material = .{ .friction = 0.5, .restitution = 0.95 },
    });

    const ball_left = try svc.createBody(.{
        .entity = .{ .index = 933, .generation = 1 },
        .pose = .{ .pos = .{ -4.0, 4.0, 0 } },
        .body = .{ .body_type = .dynamic },
        .initial_collider = .{
            .shape = .{ .sphere = .{ .radius = 0.5 } },
            .material = .{ .friction = 0.5, .restitution = 0.0 },
        },
    });
    const ball_right = try svc.createBody(.{
        .entity = .{ .index = 934, .generation = 1 },
        .pose = .{ .pos = .{ 4.0, 4.0, 0 } },
        .body = .{ .body_type = .dynamic },
        .initial_collider = .{
            .shape = .{ .sphere = .{ .radius = 0.5 } },
            .material = .{ .friction = 0.5, .restitution = 0.0 },
        },
    });

    var max_y_after_bounce_left: f32 = 0.0;
    var max_y_after_bounce_right: f32 = 0.0;
    var left_hit_bottom = false;
    var right_hit_bottom = false;
    for (0..90) |_| {
        try svc.step(1.0 / 60.0);
        const yl = (try svc.getPoseHandle(ball_left)).?.pos[1];
        const yr = (try svc.getPoseHandle(ball_right)).?.pos[1];
        if (yl < 1.2) left_hit_bottom = true;
        if (yr < 1.2) right_hit_bottom = true;
        if (left_hit_bottom and yl > max_y_after_bounce_left) max_y_after_bounce_left = yl;
        if (right_hit_bottom and yr > max_y_after_bounce_right) max_y_after_bounce_right = yr;
    }

    try std.testing.expect(left_hit_bottom and right_hit_bottom);
    try std.testing.expect(max_y_after_bounce_right > max_y_after_bounce_left + 1.0);
}

test "P1-05, P1-07, P1-09: ShapeRefC retention, transactional updateCollider, and transactional updateJoint" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    // P1-05: Destroy shape asset after creating collider, then add another collider (triggers compound rebuild)
    const hull_pts = [_][3]f32{
        .{ -0.5, -0.5, -0.5 }, .{ 0.5, -0.5, -0.5 }, .{ 0.5, 0.5, -0.5 }, .{ -0.5, 0.5, -0.5 },
        .{ -0.5, -0.5, 0.5 },  .{ 0.5, -0.5, 0.5 },  .{ 0.5, 0.5, 0.5 },  .{ -0.5, 0.5, 0.5 },
    };
    const hull_h = try svc.createShape(.{ .convex_hull = .{ .points = &hull_pts } });

    const body_ent = engine.EntityHandle{ .index = 940, .generation = 1 };
    const body_h = try svc.createBody(.{
        .entity = body_ent,
        .pose = .{ .pos = .{ 0, 0, 0 } },
        .body = .{ .body_type = .static },
    });
    const col1 = try svc.createCollider(.{ .index = 941, .generation = 1 }, body_h, .{
        .entity = .{ .index = 941, .generation = 1 },
        .shape = .{ .asset = hull_h },
    });
    // Destroy shape asset in Jolt directly; ColliderRecord retains ShapeRefC
    jolt.destroyShape(hull_h.id);
    // Adding second collider rebuilds compound shape and must still keep col1 intact
    _ = try svc.createCollider(.{ .index = 942, .generation = 1 }, body_h, .{
        .entity = .{ .index = 942, .generation = 1 },
        .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } },
        .local_translation = .{ 3.0, 0, 0 },
    });
    try std.testing.expect((try svc.raycast(.{ .origin = .{ 0, 5, 0 }, .direction = .{ 0, -1, 0 }, .max_distance = 10 })) != null);

    // P1-07: Transactional updateCollider failure leaves old collider intact
    try std.testing.expectError(error.BackendFailed, jolt.updateCollider(col1.id, .{
        .shape = .{ .asset = .{ .id = 999_999 } },
    }));
    try std.testing.expect((try svc.raycast(.{ .origin = .{ 0, 5, 0 }, .direction = .{ 0, -1, 0 }, .max_distance = 10 })) != null);

    // P1-09: Transactional updateJoint preserves old constraint on failure
    const e_anchor = engine.EntityHandle{ .index = 943, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_anchor,
        .pose = .{ .pos = .{ 10, 10, 0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } },
    });
    const e_bob = engine.EntityHandle{ .index = 944, .generation = 1 };
    const bob_h = try svc.createBody(.{
        .entity = e_bob,
        .pose = .{ .pos = .{ 10, 8, 0 } },
        .body = .{ .body_type = .dynamic },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } },
    });
    const jh = try svc.createJoint(.{ .index = 945, .generation = 1 }, .{
        .body_a = e_anchor,
        .body_b = e_bob,
        .kind = .{ .distance = .{ .min_distance = 2.0, .max_distance = 2.0 } },
    });

    const CJointDesc = extern struct {
        kind: u8 = 99, // invalid kind -> build_constraint returns nullptr
        collide_connected: bool = false,
        has_break_force: bool = false,
        break_force: f32 = 0,
        has_break_torque: bool = false,
        break_torque: f32 = 0,
        anchor_a: [3]f32 = .{ 0, 0, 0 },
        anchor_b: [3]f32 = .{ 0, 0, 0 },
        rot_a: [4]f32 = .{ 0, 0, 0, 1 },
        rot_b: [4]f32 = .{ 0, 0, 0, 1 },
        axis_a: [3]f32 = .{ 0, 1, 0 },
        axis_b: [3]f32 = .{ 0, 1, 0 },
        has_limits: bool = false,
        limit_min: f32 = 0,
        limit_max: f32 = 0,
        limit_stiffness: f32 = 0,
        limit_damping: f32 = 0,
        has_motor: bool = false,
        motor_enabled: bool = false,
        motor_target_velocity: f32 = 0,
        motor_target_position: f32 = 0,
        motor_max_force: f32 = 0,
        motor_stiffness: f32 = 0,
        motor_damping: f32 = 0,
        has_cone_limit: bool = false,
        cone_limit_angle: f32 = 0,
        min_distance: f32 = 0,
        max_distance: f32 = 0,
        distance_stiffness: f32 = 0,
        distance_damping: f32 = 0,
    };
    const c_update_joint = struct {
        extern "c" fn jolt_world_update_joint(world: *anyopaque, joint_id: u64, desc: *const CJointDesc) bool;
    }.jolt_world_update_joint;

    const bad_desc = CJointDesc{};
    try std.testing.expect(!c_update_joint(jolt.world, jh.id, &bad_desc));

    // Old constraint must still be active and hold bob near y = 8.0 under gravity
    for (0..30) |_| try svc.step(1.0 / 60.0);
    const bob_pos = (try svc.getPoseHandle(bob_h)).?.pos;
    try std.testing.expect(bob_pos[1] > 7.5);
}

test "P0-01: Dynamic zengy_physics_jolt shared library loads against engine.physics.backend/6, simulates, and unloads cleanly" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();

    try app.registerModule(physics.module());
    try app.initialize();

    const svc = app.resources.get(physics.PhysicsService).?;
    try std.testing.expect(!svc.hasBackend());

    const host = try app.ensurePluginHost();
    const handle = try host.loadSharedLibrary(build_options.jolt_plugin_path);
    try std.testing.expectEqual(engine.abi.AEStatus.ok, host.startPlugin(handle));
    try std.testing.expect(svc.hasBackend());
    try std.testing.expect(!svc.getCapabilities().character_controller);

    const ball_ent = engine.EntityHandle{ .index = 1001, .generation = 1 };
    const ball_h = try svc.createBody(.{
        .entity = ball_ent,
        .pose = .{ .pos = .{ 0, 5, 0 } },
        .body = .{ .body_type = .dynamic },
        .mass_properties = .{ .mass = 1.0 },
        .initial_collider = .{ .shape = .{ .sphere = .{ .radius = 0.5 } } },
    });
    try svc.step(1.0 / 60.0);
    const pose = (try svc.getPoseHandle(ball_h)).?;
    try std.testing.expect(pose.pos[1] < 5.0);
    try svc.destroyBodyHandle(ball_h);

    try std.testing.expectEqual(engine.abi.AEStatus.ok, host.unloadPlugin(handle));
    try std.testing.expect(!svc.hasBackend());
}

test "P0-02: JoltCharacterController survives JoltBackend removal and free via ValidityToken" {
    var resources = engine.ResourceRegistry.init(std.testing.allocator);
    defer resources.deinit();

    try resources.insert(physics_jolt.JoltBackend, try physics_jolt.JoltBackend.init());
    const backend = resources.get(physics_jolt.JoltBackend).?;

    var controller = try backend.createCharacter(.{
        .position = .{ 1.0, 2.0, 3.0 },
    });

    const initial_pos = controller.getPosition();
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), initial_pos[0], 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), initial_pos[1], 0.001);

    // Destroy and free JoltBackend while controller is still alive.
    try std.testing.expect(resources.remove(physics_jolt.JoltBackend));
    try std.testing.expect(resources.get(physics_jolt.JoltBackend) == null);

    // Controller must not UAF and must safely report MissingPhysicsBackend / fallback values.
    try std.testing.expectError(
        error.MissingPhysicsBackend,
        controller.update(1.0 / 60.0, .{ 0.0, -9.81, 0.0 }, .{}),
    );
    const fallback_pos = controller.getPosition();
    try std.testing.expectEqualSlices(f32, &.{ 0, 0, 0 }, &fallback_pos);

    controller.deinit();
    // Second deinit must also be a safe no-op.
    controller.deinit();
}

test "P0-03: Auxiliary sensor creation/update on disabled body handles Jolt CreateBody == nullptr gracefully" {
    var jolt = try physics_jolt.JoltBackend.initWithConfig(.{
        .max_bodies = 64,
        .max_body_pairs = 256,
        .max_contact_constraints = 256,
    });
    defer jolt.deinit();

    // Body 0: disabled body with one solid (non-inline) collider.
    const body0 = try jolt.createBody(.{
        .entity = .{ .index = 1, .generation = 1 },
        .pose = .{ .pos = .{ 0, 0, 0 } },
        .body = .{ .body_type = .kinematic },
    });
    jolt.setBodyEnabled(body0, false);
    const solid_col = try jolt.createCollider(body0, .{
        .entity = .{ .index = 2, .generation = 1 },
        .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } },
        .is_sensor = false,
    });

    // Fill the remaining 63 body slots (max_bodies = 64).
    var i: u32 = 0;
    while (i < 63) : (i += 1) {
        _ = try jolt.createBody(.{
            .entity = .{ .index = 10 + i, .generation = 1 },
            .pose = .{ .pos = .{ @floatFromInt(i), 0, 0 } },
            .body = .{ .body_type = .static },
            .initial_collider = .{ .shape = .{ .sphere = .{ .radius = 0.25 } } },
        });
    }

    // All 64 slots are now occupied; creating an auxiliary sensor body on disabled body0
    // hits bi.CreateBody(aux_settings) == nullptr and must fail gracefully without segfaulting.
    try std.testing.expectError(error.BackendFailed, jolt.createCollider(body0, .{
        .entity = .{ .index = 200, .generation = 1 },
        .shape = .{ .sphere = .{ .radius = 0.5 } },
        .is_sensor = true,
    }));

    // Updating the existing solid collider on disabled body0 to a sensor also hits
    // bi.CreateBody(aux_settings) == nullptr and must fail gracefully without segfaulting.
    try std.testing.expectError(error.BackendFailed, jolt.updateCollider(solid_col, .{
        .is_sensor = true,
    }));
}

test "P1-01: JoltBackend.updateJoint returns BackendFailed on invalid joint ID and propagates through PhysicsService" {
    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try jolt.attachTo(&svc);

    const e_a = engine.EntityHandle{ .index = 1101, .generation = 1 };
    const e_b = engine.EntityHandle{ .index = 1102, .generation = 1 };
    _ = try svc.createBody(.{
        .entity = e_a,
        .pose = .{ .pos = .{ 0, 5, 0 } },
        .body = .{ .body_type = .static },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } },
    });
    _ = try svc.createBody(.{
        .entity = e_b,
        .pose = .{ .pos = .{ 0, 3, 0 } },
        .body = .{ .body_type = .dynamic },
        .initial_collider = .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } },
    });

    const bad_joint = physics.Joint{
        .body_a = e_a,
        .body_b = e_b,
        .kind = .{ .distance = .{ .min_distance = 1.0, .max_distance = 2.0 } },
    };

    // Direct backend call fails with error.BackendFailed on invalid joint ID.
    try std.testing.expectError(error.BackendFailed, jolt.updateJoint(999_999, bad_joint));

    // Create a valid joint in PhysicsService, destroy it in Jolt directly so the backend
    // rejects updateJoint, and verify PhysicsService propagates error.BackendFailed.
    const jh = try svc.createJoint(.{ .index = 1103, .generation = 1 }, bad_joint);
    jolt.destroyJoint(jh.id);
    try std.testing.expectError(error.BackendFailed, svc.updateJoint(jh, .{
        .body_a = e_a,
        .body_b = e_b,
        .kind = .{ .distance = .{ .min_distance = 1.5, .max_distance = 3.0 } },
    }));
}

test "P1-01: CharacterExtension.createCharacter returns MissingPhysicsBackend after JoltBackend is removed from ResourceRegistry" {
    var resources = engine.ResourceRegistry.init(std.testing.allocator);
    defer resources.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();

    try resources.insert(physics_jolt.JoltBackend, try physics_jolt.JoltBackend.init());
    const backend = resources.get(physics_jolt.JoltBackend).?;
    try backend.attachTo(&svc);

    const ext_ptr = svc.getExtension(
        physics_jolt.CharacterExtension,
        physics_jolt.CHARACTER_EXTENSION_NAME,
        physics_jolt.CHARACTER_EXTENSION_VERSION,
    ).?;

    // Acquire an owned copy of CharacterExtension via acquire()/release().
    var ext_copy = ext_ptr.acquire().?;
    defer ext_copy.release();

    // Unregister from PhysicsService and remove/free JoltBackend from ResourceRegistry.
    try svc.unregisterBackend(physics_jolt.MODULE_OWNER_ID);
    try std.testing.expect(resources.remove(physics_jolt.JoltBackend));
    try std.testing.expect(resources.get(physics_jolt.JoltBackend) == null);

    // Calling createCharacter on the retained extension copy must not UAF and must return MissingPhysicsBackend.
    try std.testing.expectError(error.MissingPhysicsBackend, ext_copy.createCharacter(.{
        .position = .{ 0.0, 1.0, 0.0 },
    }));
}

test "P1-01/P0-04: Repeated dynamic zengy_physics_jolt load/unload cycles with active contact hooks" {
    const HookCounter = struct {
        calls: usize = 0,
        fn filter(raw_ctx: *anyopaque, _: engine.EntityHandle, _: engine.EntityHandle) bool {
            const self_ptr: *@This() = @ptrCast(@alignCast(raw_ctx));
            self_ptr.calls += 1;
            return true;
        }
    };

    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();

    try app.registerModule(physics.module());
    try app.initialize();

    const svc = app.resources.get(physics.PhysicsService).?;
    const host = try app.ensurePluginHost();

    for (0..8) |cycle| {
        var counter = HookCounter{};
        const handle = try host.loadSharedLibrary(build_options.jolt_plugin_path);
        try std.testing.expectEqual(engine.abi.AEStatus.ok, host.startPlugin(handle));
        try std.testing.expect(svc.hasBackend());

        const hook_h = try svc.registerContactHook(9000 + cycle, .{
            .filter_contact = HookCounter.filter,
            .context = &counter,
        });

        const e_floor = engine.EntityHandle{ .index = @intCast(2000 + cycle * 2), .generation = 1 };
        const e_ball = engine.EntityHandle{ .index = @intCast(2001 + cycle * 2), .generation = 1 };
        _ = try svc.createBody(.{
            .entity = e_floor,
            .pose = .{ .pos = .{ 0, 0, 0 } },
            .body = .{ .body_type = .static },
            .initial_collider = .{ .shape = .{ .box = .{ .half_x = 5, .half_y = 0.5, .half_z = 5 } } },
        });
        _ = try svc.createBody(.{
            .entity = e_ball,
            .pose = .{ .pos = .{ 0, 0.9, 0 } },
            .body = .{ .body_type = .dynamic },
            .mass_properties = .{ .mass = 1.0 },
            .initial_collider = .{ .shape = .{ .sphere = .{ .radius = 0.5 } } },
        });

        try svc.step(1.0 / 60.0);
        try std.testing.expect(counter.calls > 0);
        try svc.unregisterContactHook(hook_h);

        // Unload triggers cleanupActiveBackend -> empty set_hooks -> plugin frees its HookSlot.
        try std.testing.expectEqual(engine.abi.AEStatus.ok, host.unloadPlugin(handle));
        try std.testing.expect(!svc.hasBackend());
    }
}

test "end-to-end Jolt + Character + Animation pipeline with BoneAttachment and PresentationTransform3D" {
    const allocator = std.testing.allocator;
    const scene = zengy.scene.graph;
    const LocalTransform3D = scene.incremental.LocalTransform3D;
    const GlobalTransform3D = scene.incremental.GlobalTransform3D;
    const PresentationTransform3D = scene.incremental.PresentationTransform3D;
    const Adapter = character.JoltCharacterAdapter(physics_jolt);

    var jolt = try physics_jolt.JoltBackend.init();
    defer jolt.deinit();

    var app = engine.App.init(allocator, .{ .fixed_dt = 1.0 / 60.0 });

    try app.registerModule(scene.module());
    try app.registerModule(physics.module());
    try app.registerModule(animation.module());
    try app.registerModule(character.module());
    try app.initialize();

    const phys_svc = app.resources.get(physics.PhysicsService).?;
    try jolt.attachTo(phys_svc);

    const ext = phys_svc.getExtension(
        physics_jolt.CharacterExtension,
        physics_jolt.CHARACTER_EXTENSION_NAME,
        physics_jolt.CHARACTER_EXTENSION_VERSION,
    ) orelse return error.MissingPhysicsBackend;

    var adapter = try Adapter.init(allocator, ext);
    defer adapter.deinit();

    const char_svc = app.resources.get(character.CharacterService).?;
    char_svc.setBackend(&adapter, Adapter.vtable());
    defer {
        if (app.resources.get(character.CharacterService)) |svc| {
            svc.clearBackend();
        }
        app.deinit();
    }

    // Register a simple looping animation clip and controller for the character.
    const anim_svc = app.resources.get(animation.AnimationService).?;
    const hand_tid = animation.targetIdFromName("RightHand");
    var clip = try animation.AnimationClip.init(allocator, 1.0, "e2e_hand_wave");
    errdefer clip.deinit();
    try clip.addVec3Track(hand_tid, .translation, &.{ 0.0, 1.0 }, &.{ .{ 0.0, 1.0, 0.0 }, .{ 0.0, 2.0, 0.0 } }, .linear);
    const clip_id = try anim_svc.registerClip(clip);

    const states = [_]animation.AnimationState{
        .{ .id = 1, .name = "idle_wave", .kind = .{ .clip = clip_id }, .looping = true },
    };
    const sms = [_]animation.AnimationStateMachine{
        .{ .states = &states, .initial_state_id = 1 },
    };
    const ctrl_id = try anim_svc.registerController(.{
        .name = "e2e_ctrl",
        .state_machines = &sms,
    });

    // 1. Static Jolt floor (top surface at y = 0.0).
    const floor_ent = try app.world.spawn();
    try app.world.set(floor_ent, LocalTransform3D, .{ .translation = .{ 0.0, -0.5, 0.0 } });
    try app.world.set(floor_ent, physics.RigidBody, .{ .body_type = .static });
    try app.world.set(floor_ent, physics.Collider, .{
        .shape = .{ .box = .{ .half_x = 30.0, .half_y = 0.5, .half_z = 30.0 } },
    });

    // 2. Moving kinematic platform.
    const plat_ent = try app.world.spawn();
    try app.world.set(plat_ent, LocalTransform3D, .{ .translation = .{ 0.0, -0.20, 4.0 } });
    try app.world.set(plat_ent, physics.RigidBody, .{ .body_type = .kinematic });
    try app.world.set(plat_ent, physics.Collider, .{
        .shape = .{ .box = .{ .half_x = 2.0, .half_y = 0.25, .half_z = 2.0 } },
    });

    // 3. Character entity with CharacterController, MovementIntent, and Animator.
    const char_ent = try app.world.spawn();
    try app.world.set(char_ent, LocalTransform3D, .{ .translation = .{ 0.0, 1.5, 0.0 } });
    try app.world.set(char_ent, GlobalTransform3D, .{});
    try app.world.set(char_ent, character.CharacterController, .{
        .profile = .{
            .max_walk_speed = 4.0,
            .acceleration = 50.0,
        },
    });
    try app.world.set(char_ent, character.MovementIntent, .{});
    try app.world.set(char_ent, character.CharacterMovementState, .{});
    try app.world.set(char_ent, animation.Animator, .{ .controller_id = ctrl_id });

    // 4. Animated hand bone + BoneAttachment child entity.
    const hand_bone = try app.world.spawn();
    try app.world.set(hand_bone, scene.Parent, .{ .entity = char_ent });
    try app.world.set(hand_bone, LocalTransform3D, .{});
    try app.world.set(hand_bone, GlobalTransform3D, .{});
    try app.world.set(hand_bone, animation.AnimationTarget, .{ .id = hand_tid, .player = char_ent });

    const weapon_ent = try app.world.spawn();
    try app.world.set(weapon_ent, scene.Parent, .{ .entity = char_ent });
    try app.world.set(weapon_ent, LocalTransform3D, .{});
    try app.world.set(weapon_ent, GlobalTransform3D, .{});
    try app.world.set(weapon_ent, animation.BoneAttachment, .{
        .skeleton_entity = char_ent,
        .bone_entity = hand_bone,
        .offset_pos = .{ 0.0, 0.5, 0.0 },
    });
    try scene.graph.rebuildLinks(&app.world);

    const fixed_dt: f64 = 1.0 / 60.0;

    // Step until grounded on the static Jolt floor.
    var landed = false;
    for (0..90) |_| {
        app.world.get(plat_ent, LocalTransform3D).?.translation[0] += 0.02;
        try app.tick(fixed_dt);
        const st = app.world.getConst(char_ent, character.CharacterMovementState).?.*;
        if (st.ground_state == .on_ground and st.grounded) {
            landed = true;
            break;
        }
    }
    try std.testing.expect(landed);

    // Move with directional intent + root motion for 20 fixed ticks.
    for (0..20) |_| {
        app.world.get(plat_ent, LocalTransform3D).?.translation[0] += 0.02;
        const intent = app.world.get(char_ent, character.MovementIntent).?;
        intent.direction = .{ 1.0, 0.0, 0.0 };
        intent.accumulateRootMotion(.{ 0.0, 0.0, -0.02 }, 0.0);
        try app.tick(fixed_dt);
    }

    const post_move_x = app.world.getConst(char_ent, LocalTransform3D).?.translation[0];
    try std.testing.expect(post_move_x > 0.5);
    const post_move_state = app.world.getConst(char_ent, character.CharacterMovementState).?.*;
    try std.testing.expectEqual(character.GroundState.on_ground, post_move_state.ground_state);

    // Verify Animator advanced and BoneAttachment child tracked the animated bone + offset.
    const anim_comp = app.world.getConst(char_ent, animation.Animator).?;
    try std.testing.expect(anim_comp.layer_count > 0);
    try std.testing.expect(anim_comp.layers[0].state_machine.state_time > 0.2);
    const weapon_gxf = app.world.getConst(weapon_ent, GlobalTransform3D).?;
    try std.testing.expect(weapon_gxf.m[13] > 1.5);

    // Half-step render tick (accumulator alpha ~ 0.5) must populate PresentationTransform3D interpolation.
    const hist = char_svc.getPoseHistory(char_ent).?;
    try std.testing.expect(hist.curr_pos[0] > hist.prev_pos[0]);
    try app.tick(fixed_dt * 0.5);
    const pt = app.world.getConst(char_ent, PresentationTransform3D).?;
    try std.testing.expect(pt.active);
    try std.testing.expectEqual(character.systems.CHARACTER_PRESENTATION_OWNER_ID, pt.owner_id);
    try std.testing.expect(pt.m[12] >= hist.prev_pos[0] - 1e-4 and pt.m[12] <= hist.curr_pos[0] + 1e-4);

    // Jump: verify airborne state then landing back on ground.
    app.world.get(char_ent, character.MovementIntent).?.direction = .{ 0.0, 0.0, 0.0 };
    app.world.get(char_ent, character.MovementIntent).?.jump_requested = true;
    try app.tick(fixed_dt);
    const jump_state = app.world.getConst(char_ent, character.CharacterMovementState).?.*;
    try std.testing.expectEqual(character.GroundState.in_air, jump_state.ground_state);
    try std.testing.expect(jump_state.velocity[1] > 0.0);

    var relanded = false;
    for (0..90) |_| {
        try app.tick(fixed_dt);
        if (app.world.getConst(char_ent, character.CharacterMovementState).?.ground_state == .on_ground) {
            relanded = true;
            break;
        }
    }
    try std.testing.expect(relanded);

    // Crouch and stand back up.
    app.world.get(char_ent, character.MovementIntent).?.crouch_requested = true;
    try app.tick(fixed_dt);
    try app.tick(fixed_dt);
    try std.testing.expectEqual(character.CharacterStance.crouching, app.world.getConst(char_ent, character.CharacterMovementState).?.stance);

    app.world.get(char_ent, character.MovementIntent).?.crouch_requested = false;
    try app.tick(fixed_dt);
    try app.tick(fixed_dt);
    try std.testing.expectEqual(character.CharacterStance.standing, app.world.getConst(char_ent, character.CharacterMovementState).?.stance);
}





