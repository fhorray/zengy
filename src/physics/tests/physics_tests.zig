const std = @import("std");
const engine = @import("engine");
const scene = @import("scene");
const LocalTransform3D = scene.incremental.LocalTransform3D;
const physics = @import("physics");
const mock_backend = @import("mock_backend.zig");

const MockBackend = mock_backend.MockBackend;

test "PhysicsService works in headless no-op mode and returns MissingPhysicsBackend for queries" {
    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();

    try std.testing.expect(!svc.hasBackend());
    try svc.step(1.0 / 60.0);
    try std.testing.expectEqual(@as(u64, 1), svc.step_count);
    try std.testing.expectEqual(@as(u64, 0), svc.active_step_count);

    try std.testing.expectError(
        error.MissingPhysicsBackend,
        svc.raycast(.{
            .origin = .{ 0, 0, 0 },
            .direction = .{ 0, -1, 0 },
            .max_distance = 10.0,
        }),
    );

    var overlap_buf: [8]engine.EntityHandle = undefined;
    try std.testing.expectError(
        error.MissingPhysicsBackend,
        svc.overlapSphere(.{ 0, 0, 0 }, 5.0, .{}, &overlap_buf),
    );
}

test "PhysicsService enforces exclusive backend ownership for Zig and C-ABI backends" {
    var m1 = MockBackend.init(std.testing.allocator);
    defer m1.deinit();
    var m2 = MockBackend.init(std.testing.allocator);
    defer m2.deinit();

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();

    try svc.registerBackend(100, MockBackend.vtable(), &m1);
    try std.testing.expectEqual(@as(u64, 100), svc.activeOwnerId());

    // A second backend must be rejected instead of silently overwriting the first.
    try std.testing.expectError(
        error.BackendAlreadyRegistered,
        svc.registerBackend(200, MockBackend.vtable(), &m2),
    );

    // A C-ABI plugin must also be rejected while a Zig backend owns the service.
    const fake_c_vt = physics.cabi.Backend{};
    try std.testing.expectError(
        error.BackendAlreadyRegistered,
        physics.cabi.attachPlugin(&svc.slot, 300, &fake_c_vt, &m2),
    );

    // Wrong owner cannot unregister.
    try std.testing.expectError(error.InvalidBackendOwner, svc.unregisterBackend(200));
    try std.testing.expect(svc.hasBackend());

    // Right owner unregisters cleanly and bumps epoch.
    const prev_epoch = svc.backend_epoch;
    try svc.unregisterBackend(100);
    try std.testing.expect(!svc.hasBackend());
    try std.testing.expectEqual(prev_epoch +% 1, svc.backend_epoch);

    // Now C-ABI slot can attach and protects against another plugin overwriting or detaching it.
    try physics.cabi.attachPlugin(&svc.slot, 300, &fake_c_vt, &m2);
    try std.testing.expect(!physics.cabi.detachPlugin(&svc.slot, 400));
    try std.testing.expect(svc.hasPluginBackend());
    try std.testing.expect(physics.cabi.detachPlugin(&svc.slot, 300));
    try std.testing.expect(!svc.hasPluginBackend());
}

test "PhysicsService distinguishes UnsupportedPhysicsCapability from a query miss" {
    var m = MockBackend.init(std.testing.allocator);
    defer m.deinit();
    m.caps.raycast = false;
    m.caps.overlap = false;

    var svc = physics.PhysicsService.init(std.testing.allocator);
    defer svc.deinit();
    try svc.registerBackend(10, MockBackend.vtable(), &m);

    try std.testing.expectError(
        error.UnsupportedPhysicsCapability,
        svc.raycast(.{
            .origin = .{ 0, 5, 0 },
            .direction = .{ 0, -1, 0 },
            .max_distance = 10.0,
        }),
    );

    var buf: [4]engine.EntityHandle = undefined;
    try std.testing.expectError(
        error.UnsupportedPhysicsCapability,
        svc.overlapSphere(.{ 0, 0, 0 }, 2.0, .{}, &buf),
    );

    // Enable raycast: a miss returns `null` rather than an error.
    m.caps.raycast = true;
    const hit = try svc.raycast(.{
        .origin = .{ 0, 5, 0 },
        .direction = .{ 0, -1, 0 },
        .max_distance = 10.0,
    });
    try std.testing.expect(hit == null);
}

test "First-tick sync updates LocalTransform3D immediately on the first fixed step (P0 fix)" {
    var app = engine.App.init(std.testing.allocator, .{ .fixed_dt = 1.0 / 60.0 });
    defer app.deinit();
    try app.registerModule(physics.module());
    try app.initialize();

    const svc = app.resources.get(physics.PhysicsService).?;
    var mock = MockBackend.init(std.testing.allocator);
    defer mock.deinit();
    try svc.registerBackend(42, MockBackend.vtable(), &mock);
    defer svc.unregisterBackend(42) catch {};

    const e = try app.world.spawn();
    try app.world.set(e, LocalTransform3D, .{ .translation = .{ 0, 10, 0 } });
    try app.world.set(e, physics.RigidBody, .{ .body_type = .dynamic });
    try app.world.set(e, physics.Collider, .{ .shape = .{ .box = .{ .half_x = 0.5, .half_y = 0.5, .half_z = 0.5 } } });

    // Single fixed tick must create body, create separate collider, step, and write back pose on tick 1!
    try app.tickFixed();
    try std.testing.expectEqual(@as(u32, 1), mock.create_body_calls);
    try std.testing.expectEqual(@as(u32, 1), mock.create_collider_calls);
    try std.testing.expectEqual(@as(u64, 1), svc.active_step_count);

    const xf = app.world.getConst(e, LocalTransform3D).?;
    try std.testing.expect(xf.translation[1] < 10.0);
    try std.testing.expect(app.world.has(e, physics.PhysicsBodyHandle));
    try std.testing.expect(app.world.has(e, physics.PhysicsColliderHandle));
}

test "GravityScale, MassProperties, Velocity, ExternalForce, and ExternalImpulse sync accurately" {
    var app = engine.App.init(std.testing.allocator, .{ .fixed_dt = 1.0 / 60.0 });
    defer app.deinit();
    try app.registerModule(physics.module());
    try app.initialize();

    const svc = app.resources.get(physics.PhysicsService).?;
    var mock = MockBackend.init(std.testing.allocator);
    defer mock.deinit();
    try svc.registerBackend(42, MockBackend.vtable(), &mock);
    defer svc.unregisterBackend(42) catch {};

    const normal_body = try app.world.spawn();
    try app.world.set(normal_body, LocalTransform3D, .{ .translation = .{ 0, 10, 0 } });
    try app.world.set(normal_body, physics.RigidBody, .{ .body_type = .dynamic });
    try app.world.set(normal_body, physics.GravityScale, .{ .scale = 1.0 });
    try app.world.set(normal_body, physics.Velocity, .{});

    const zero_grav_body = try app.world.spawn();
    try app.world.set(zero_grav_body, LocalTransform3D, .{ .translation = .{ 2, 10, 0 } });
    try app.world.set(zero_grav_body, physics.RigidBody, .{ .body_type = .dynamic });
    try app.world.set(zero_grav_body, physics.GravityScale, .{ .scale = 0.0 });
    try app.world.set(zero_grav_body, physics.MassProperties, .{ .mass = 2.0 });
    try app.world.set(zero_grav_body, physics.ExternalForce, .{ .force = .{ 0, 0, 0 } });

    try app.tickFixed();
    // Zero force never calls applyForce on backend.
    try std.testing.expectEqual(@as(u32, 0), mock.force_calls);
    try std.testing.expect(app.world.getConst(normal_body, LocalTransform3D).?.translation[1] < 10.0);
    try std.testing.expectApproxEqAbs(@as(f32, 10.0), app.world.getConst(zero_grav_body, LocalTransform3D).?.translation[1], 0.0001);

    // Apply impulse once via ExternalImpulse -> applied once and cleared.
    try app.world.set(zero_grav_body, physics.ExternalImpulse, .{ .impulse = .{ 10, 0, 0 } });
    try app.world.set(zero_grav_body, physics.Velocity, .{});
    try app.tickFixed();
    try std.testing.expectEqual(@as(u32, 1), mock.impulse_calls);
    // 10 Ns / 2 kg = 5 m/s along X.
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), app.world.getConst(zero_grav_body, physics.Velocity).?.linear[0], 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), app.world.getConst(zero_grav_body, physics.ExternalImpulse).?.impulse[0], 0.0001);

    try app.tickFixed();
    try std.testing.expectEqual(@as(u32, 1), mock.impulse_calls);
}

test "Lifecycle reaps orphan bodies and colliders on despawn, component removal, and backend swap" {
    var app = engine.App.init(std.testing.allocator, .{ .fixed_dt = 1.0 / 60.0 });
    defer app.deinit();
    try app.registerModule(physics.module());
    try app.initialize();

    const svc = app.resources.get(physics.PhysicsService).?;
    var mock = MockBackend.init(std.testing.allocator);
    defer mock.deinit();
    try svc.registerBackend(42, MockBackend.vtable(), &mock);
    defer svc.unregisterBackend(42) catch {};

    const a = try app.world.spawn();
    try app.world.set(a, LocalTransform3D, .{});
    try app.world.set(a, physics.RigidBody, .{});
    try app.world.set(a, physics.Collider, .{ .shape = .{ .sphere = .{ .radius = 0.5 } } });

    const b = try app.world.spawn();
    try app.world.set(b, LocalTransform3D, .{});
    try app.world.set(b, physics.RigidBody, .{});
    try app.world.set(b, physics.Collider, .{ .shape = .{ .sphere = .{ .radius = 0.5 } } });

    const c = try app.world.spawn();
    try app.world.set(c, LocalTransform3D, .{});
    try app.world.set(c, physics.RigidBody, .{});
    try app.world.set(c, physics.Collider, .{ .shape = .{ .sphere = .{ .radius = 0.5 } } });

    try app.tickFixed();
    try std.testing.expectEqual(@as(usize, 3), mock.liveBodyCount());
    try std.testing.expectEqual(@as(usize, 3), mock.liveColliderCount());

    // Despawn `a`, remove `RigidBody` from `b`, remove `LocalTransform3D` from `c`.
    _ = try app.world.despawn(a);
    _ = try app.world.remove(b, physics.RigidBody);
    _ = try app.world.remove(c, LocalTransform3D);
    try app.tickFixed();

    try std.testing.expectEqual(@as(usize, 0), mock.liveBodyCount());
    try std.testing.expectEqual(@as(usize, 0), mock.liveColliderCount());
    try std.testing.expectEqual(@as(usize, 0), svc.live_bodies.count());

    // Failed createBody is not retried every tick until PhysicsBodyHandle is removed.
    mock.fail_create = true;
    mock.create_body_calls = 0;
    const d = try app.world.spawn();
    try app.world.set(d, LocalTransform3D, .{});
    try app.world.set(d, physics.RigidBody, .{});
    try app.tickFixed();
    try app.tickFixed();
    try app.tickFixed();
    try std.testing.expectEqual(@as(u32, 1), mock.create_body_calls);

    // Retry after fixing backend and removing PhysicsBodyHandle.
    mock.fail_create = false;
    _ = try app.world.remove(d, physics.PhysicsBodyHandle);
    try app.tickFixed();
    try std.testing.expectEqual(@as(usize, 1), mock.liveBodyCount());

    // Replacing backend cleans up old bodies and recreates on new backend.
    var mock2 = MockBackend.init(std.testing.allocator);
    defer mock2.deinit();
    svc.setBackend(MockBackend.vtable(), &mock2);
    defer svc.setBackend(null, null);
    try std.testing.expectEqual(@as(usize, 0), mock.liveBodyCount());
    try app.tickFixed();
    try std.testing.expectEqual(@as(usize, 1), mock2.liveBodyCount());
}

test "Extensibility: third-party gameplay plugin operates solely through public physics API and sets" {
    const WindPlugin = struct {
        fn applyWind(ctx: *engine.SystemContext) !void {
            const svc = ctx.resources.get(physics.PhysicsService) orelse return;
            var q = try ctx.query(.{ .read = .{physics.RigidBody} });
            defer q.deinit();
            while (q.next()) |row| {
                if (row.read(physics.RigidBody).body_type == .dynamic) {
                    try svc.applyEntityForce(row.entity, .{ 20.0, 0.0, 0.0 });
                }
            }
        }
    };

    var app = engine.App.init(std.testing.allocator, .{ .fixed_dt = 1.0 / 60.0 });
    defer app.deinit();
    try app.registerModule(physics.module());
    try app.addSystem(.{
        .name = "gameplay.wind",
        .stage = .fixed_update,
        .after_sets = &.{physics.SetSyncIn.name},
        .before_sets = &.{physics.SetStep.name},
        .run = WindPlugin.applyWind,
    });
    try app.initialize();

    const svc = app.resources.get(physics.PhysicsService).?;
    var mock = MockBackend.init(std.testing.allocator);
    defer mock.deinit();
    try svc.registerBackend(99, MockBackend.vtable(), &mock);
    defer svc.unregisterBackend(99) catch {};

    const e = try app.world.spawn();
    try app.world.set(e, LocalTransform3D, .{ .translation = .{ 0, 5, 0 } });
    try app.world.set(e, physics.RigidBody, .{ .body_type = .dynamic });
    try app.world.set(e, physics.GravityScale, .{ .scale = 0.0 });
    try app.world.set(e, physics.Velocity, .{});

    try app.tickFixed();
    const vel = app.world.getConst(e, physics.Velocity).?;
    try std.testing.expect(vel.linear[0] > 0.2);
}
