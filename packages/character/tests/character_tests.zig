//! Headless unit and integration tests for `official.character` using `MockCharacterBackend`.

const std = @import("std");
const engine = @import("engine");
const scene = @import("scene");
const animation = @import("animation");
const character = @import("character");

const LocalTransform3D = scene.incremental.LocalTransform3D;
const PresentationTransform3D = scene.incremental.PresentationTransform3D;

fn setupApp(allocator: std.mem.Allocator, mock: *character.MockCharacterBackend) !engine.App {
    var app = engine.App.init(allocator, .{ .fixed_dt = 1.0 / 60.0 });
    errdefer app.deinit();

    try app.registerModule(scene.module());
    try app.registerModule(character.module());
    try app.initialize();

    const svc = app.resources.get(character.CharacterService).?;
    svc.setBackend(mock, character.MockCharacterBackend.vtable());
    return app;
}

fn spawnCharacter(app: *engine.App, pos: [3]f32, profile: character.CharacterProfile) !engine.EntityHandle {
    const e = try app.world.spawn();
    try app.world.set(e, LocalTransform3D, .{ .translation = pos });
    try app.world.set(e, character.CharacterController, .{ .profile = profile });
    try app.world.set(e, character.MovementIntent, .{});
    try app.world.set(e, character.CharacterMovementState, .{});
    return e;
}

test "character acceleration, walk/run clamping, and braking to rest" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    var app = try setupApp(allocator, &mock);
    defer app.deinit();

    const profile = character.CharacterProfile{
        .max_walk_speed = 4.0,
        .max_run_speed = 7.0,
        .acceleration = 20.0,
        .braking = 30.0,
    };
    const e = try spawnCharacter(&app, .{ 0, 1.0, 0 }, profile);

    // Accelerate in +X at walk speed.
    app.world.get(e, character.MovementIntent).?.direction = .{ 1, 0, 0 };
    for (0..30) |_| {
        try app.tick(1.0 / 60.0);
    }

    const walk_state = app.world.getConst(e, character.CharacterMovementState).?.*;
    try std.testing.expect(walk_state.grounded);
    try std.testing.expectApproxEqAbs(profile.max_walk_speed, walk_state.speed, 0.05);
    try std.testing.expectEqual(character.LocomotionState.walking, character.LocomotionState.derive(walk_state));

    // Switch to run.
    app.world.get(e, character.MovementIntent).?.run = true;
    for (0..30) |_| {
        try app.tick(1.0 / 60.0);
    }
    const run_state = app.world.getConst(e, character.CharacterMovementState).?.*;
    try std.testing.expectApproxEqAbs(profile.max_run_speed, run_state.speed, 0.05);
    try std.testing.expectEqual(character.LocomotionState.running, character.LocomotionState.derive(run_state));

    // Release input and brake to rest.
    app.world.get(e, character.MovementIntent).?.direction = .{ 0, 0, 0 };
    app.world.get(e, character.MovementIntent).?.run = false;
    for (0..30) |_| {
        try app.tick(1.0 / 60.0);
    }
    const stop_state = app.world.getConst(e, character.CharacterMovementState).?.*;
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), stop_state.speed, 0.01);
    try std.testing.expectEqual(character.LocomotionState.idle, character.LocomotionState.derive(stop_state));
}

test "jump edge consumption across multiple ticks" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    var app = try setupApp(allocator, &mock);
    defer app.deinit();

    const profile = character.CharacterProfile{ .jump_speed = 6.0, .gravity = 20.0 };
    const e = try spawnCharacter(&app, .{ 0, 0.9, 0 }, profile);

    // Settle on ground for 1 tick.
    try app.tick(1.0 / 60.0);
    try std.testing.expect(app.world.getConst(e, character.CharacterMovementState).?.grounded);

    // Request a jump once.
    app.world.get(e, character.MovementIntent).?.jump_requested = true;
    try app.tick(1.0 / 60.0);

    // Edge flag must be cleared after consumption.
    try std.testing.expect(!app.world.getConst(e, character.MovementIntent).?.jump_requested);
    const jump_state = app.world.getConst(e, character.CharacterMovementState).?.*;
    try std.testing.expect(!jump_state.grounded);
    try std.testing.expect(jump_state.velocity[1] > 5.0);
    try std.testing.expectEqual(character.LocomotionState.jumping, character.LocomotionState.derive(jump_state));

    // Advance until landing; should not re-jump automatically.
    var landed = false;
    for (0..60) |_| {
        try app.tick(1.0 / 60.0);
        const s = app.world.getConst(e, character.CharacterMovementState).?.*;
        if (s.grounded) {
            landed = true;
            break;
        }
    }
    try std.testing.expect(landed);
    // One more tick on ground must remain grounded (no double-jump).
    try app.tick(1.0 / 60.0);
    try std.testing.expect(app.world.getConst(e, character.CharacterMovementState).?.grounded);
}

test "crouch with and without ceiling clearance" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    var app = try setupApp(allocator, &mock);
    defer app.deinit();

    const profile = character.CharacterProfile{
        .capsule_radius = 0.35,
        .capsule_half_height = 0.55, // standing height = 1.8m
        .crouch_half_height = 0.25, // crouching height = 1.2m
    };
    const e = try spawnCharacter(&app, .{ 0, 0.9, 0 }, profile);
    try app.tick(1.0 / 60.0);

    // Crouch down.
    app.world.get(e, character.MovementIntent).?.crouch_requested = true;
    try app.tick(1.0 / 60.0);
    try std.testing.expectEqual(character.CharacterStance.crouching, app.world.getConst(e, character.CharacterMovementState).?.stance);

    // Place a low ceiling at 1.4m (tall enough for crouch 1.2m, too low for standing 1.8m).
    mock.ceiling_height = 1.4;
    app.world.get(e, character.MovementIntent).?.crouch_requested = false;
    try app.tick(1.0 / 60.0);
    // Must remain crouched because ceiling blocks standing.
    try std.testing.expectEqual(character.CharacterStance.crouching, app.world.getConst(e, character.CharacterMovementState).?.stance);

    // Raise ceiling above 1.8m -> character can stand back up.
    mock.ceiling_height = 2.5;
    try app.tick(1.0 / 60.0);
    try std.testing.expectEqual(character.CharacterStance.standing, app.world.getConst(e, character.CharacterMovementState).?.stance);
}

test "moving platform velocity compensation does not double-apply" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();
    mock.ground_velocity = .{ 3.0, 0.0, 0.0 };

    var app = try setupApp(allocator, &mock);
    defer app.deinit();

    const e = try spawnCharacter(&app, .{ 0, 0.9, 0 }, .{});
    // Stand still on the moving platform for 60 ticks (1 second).
    for (0..60) |_| {
        try app.tick(1.0 / 60.0);
    }

    const state = app.world.getConst(e, character.CharacterMovementState).?.*;
    const t = app.world.getConst(e, LocalTransform3D).?.*;
    // World velocity should match platform velocity (3.0 m/s), not accumulate!
    try std.testing.expectApproxEqAbs(@as(f32, 3.0), state.velocity[0], 0.05);
    // Relative speed should be ~0.
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), state.speed, 0.05);
    // Displacement over 1 second should be ~3.0m.
    try std.testing.expectApproxEqAbs(@as(f32, 3.0), t.translation[0], 0.1);
}

test "teleport request moves character and resets velocity" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    var app = try setupApp(allocator, &mock);
    defer app.deinit();

    const e = try spawnCharacter(&app, .{ 0, 0.9, 0 }, .{});
    app.world.get(e, character.MovementIntent).?.direction = .{ 1, 0, 0 };
    for (0..10) |_| {
        try app.tick(1.0 / 60.0);
    }

    // Issue teleport request with reset_velocity = true and zero intent.
    app.world.get(e, character.MovementIntent).?.direction = .{ 0, 0, 0 };
    try app.world.set(e, character.CharacterTeleportRequest, .{
        .position = .{ 25.0, 0.9, -10.0 },
        .reset_velocity = true,
    });
    try app.tick(1.0 / 60.0);

    // Request component must be removed after processing.
    try std.testing.expect(app.world.getConst(e, character.CharacterTeleportRequest) == null);
    const t = app.world.getConst(e, LocalTransform3D).?.*;
    try std.testing.expectApproxEqAbs(@as(f32, 25.0), t.translation[0], 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, -10.0), t.translation[2], 0.05);
    const state = app.world.getConst(e, character.CharacterMovementState).?.*;
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), state.speed, 0.05);
}

test "despawn cleanup reaps runtime handles" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    var app = try setupApp(allocator, &mock);
    defer app.deinit();

    const e1 = try spawnCharacter(&app, .{ 0, 0.9, 0 }, .{});
    const e2 = try spawnCharacter(&app, .{ 2, 0.9, 0 }, .{});
    try app.tick(1.0 / 60.0);

    const svc = app.resources.get(character.CharacterService).?;
    try std.testing.expectEqual(@as(usize, 2), svc.activeControllerCount());
    try std.testing.expectEqual(@as(usize, 2), mock.activeCount());

    // Despawn e1 and tick -> handle must be reaped cleanly.
    try std.testing.expect(try app.world.despawn(e1));
    try app.tick(1.0 / 60.0);
    try std.testing.expectEqual(@as(usize, 1), svc.activeControllerCount());
    try std.testing.expectEqual(@as(usize, 1), mock.activeCount());

    try std.testing.expect(try app.world.despawn(e2));
    try app.tick(1.0 / 60.0);
    try std.testing.expectEqual(@as(usize, 0), svc.activeControllerCount());
    try std.testing.expectEqual(@as(usize, 0), mock.activeCount());
}

test "1000-controller deterministic stress test" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    var app = try setupApp(allocator, &mock);
    defer app.deinit();

    const count: usize = 1000;
    for (0..count) |i| {
        const fi: f32 = @floatFromInt(i);
        const e = try spawnCharacter(&app, .{ fi * 1.5, 0.9, 0.0 }, .{});
        app.world.get(e, character.MovementIntent).?.direction = .{ 0, 0, -1 };
    }

    for (0..5) |_| {
        try app.tick(1.0 / 60.0);
    }

    const svc = app.resources.get(character.CharacterService).?;
    try std.testing.expectEqual(count, svc.activeControllerCount());
    try std.testing.expectEqual(count, mock.activeCount());
}

test "visual interpolation across mismatched render and physics steps" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    // Fixed step = 1/30s (33.3ms); render ticks at 1/60s (16.6ms).
    var app = engine.App.init(allocator, .{ .fixed_dt = 1.0 / 30.0 });
    defer app.deinit();
    try app.registerModule(scene.module());
    try app.registerModule(character.module());
    try app.initialize();

    const svc = app.resources.get(character.CharacterService).?;
    svc.setBackend(&mock, character.MockCharacterBackend.vtable());

    const e = try spawnCharacter(&app, .{ 0, 0.9, 0 }, .{ .max_walk_speed = 6.0, .acceleration = 1000.0 });
    app.world.get(e, character.MovementIntent).?.direction = .{ 1, 0, 0 };

    // Step 1: full fixed step advances 1/30s.
    try app.tick(1.0 / 30.0);
    const hist1 = svc.getPoseHistory(e).?;
    try std.testing.expect(hist1.curr_pos[0] > 0.1);

    // Step 2: another full fixed step advances curr_pos.x further.
    try app.tick(1.0 / 30.0);
    const hist2 = svc.getPoseHistory(e).?;
    try std.testing.expect(hist2.curr_pos[0] > hist2.prev_pos[0] + 0.1);

    // Step 3: half-step render tick (1/60s) does NOT run fixed_update, only update with alpha ~ 0.5.
    try app.tick(1.0 / 60.0);
    // Authoritative physics pose in LocalTransform3D must remain at hist2.curr_pos[0].
    const auth_x = app.world.getConst(e, LocalTransform3D).?.translation[0];
    try std.testing.expectApproxEqAbs(hist2.curr_pos[0], auth_x, 1e-4);

    // PresentationTransform3D must hold the visually interpolated pose.
    const pt = app.world.getConst(e, PresentationTransform3D).?;
    try std.testing.expect(pt.active);
    try std.testing.expectEqual(character.plugin.MODULE_OWNER_ID, pt.owner_id);
    const expected_mid = (hist2.prev_pos[0] + hist2.curr_pos[0]) * 0.5;
    try std.testing.expectApproxEqAbs(expected_mid, pt.m[12], 0.02);
}

test "setBackend replacement destroys old handles and recreates on new backend" {
    const allocator = std.testing.allocator;
    var mock1 = character.MockCharacterBackend.init(allocator);
    defer mock1.deinit();
    var mock2 = character.MockCharacterBackend.init(allocator);
    defer mock2.deinit();

    var app = try setupApp(allocator, &mock1);
    defer app.deinit();

    const e = try spawnCharacter(&app, .{ 1.0, 0.9, 2.0 }, .{});
    try app.tick(1.0 / 60.0);
    try std.testing.expectEqual(@as(usize, 1), mock1.activeCount());
    try std.testing.expectEqual(@as(usize, 0), mock2.activeCount());

    const svc = app.resources.get(character.CharacterService).?;
    svc.setBackend(&mock2, character.MockCharacterBackend.vtable());
    try std.testing.expectEqual(@as(usize, 0), mock1.activeCount());
    try std.testing.expectEqual(@as(usize, 0), svc.activeControllerCount());

    // Next tick recreates the controller on mock2 at its current transform.
    try app.tick(1.0 / 60.0);
    try std.testing.expectEqual(@as(usize, 0), mock1.activeCount());
    try std.testing.expectEqual(@as(usize, 1), mock2.activeCount());
    try std.testing.expect(app.world.getConst(e, character.CharacterController).?.runtime_handle != null);
}

test "module shutdown and rollback cleans up backend controllers and service" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    {
        var app = try setupApp(allocator, &mock);
        _ = try spawnCharacter(&app, .{ 0, 0.9, 0 }, .{});
        try app.tick(1.0 / 60.0);
        try std.testing.expectEqual(@as(usize, 1), mock.activeCount());
        try std.testing.expect((app.services.getService("engine.character.controller", 1) catch null) != null);
        app.deinit();
    }
    try std.testing.expectEqual(@as(usize, 0), mock.activeCount());
}

test "parented character hierarchy converts between world and local transforms" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    var app = try setupApp(allocator, &mock);
    defer app.deinit();

    const parent = try app.world.spawn();
    try app.world.set(parent, LocalTransform3D, .{ .translation = .{ 10.0, 0.0, 0.0 } });

    const child = try spawnCharacter(&app, .{ 2.0, 0.9, 0.0 }, .{});
    try scene.graph.reparent(&app.world, child, parent, .{});

    try app.tick(1.0 / 60.0);

    // Backend world X should be 10 + 2 = 12, while child LocalTransform3D.translation[0] stays ~2.0.
    const handle = app.resources.get(character.CharacterService).?.getHandle(child).?;
    const world_pos = character.MockCharacterBackend.vtable().getPosition(&mock, handle);
    try std.testing.expectApproxEqAbs(@as(f32, 12.0), world_pos[0], 0.05);
    const local_t = app.world.getConst(child, LocalTransform3D).?.*;
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), local_t.translation[0], 0.05);
}

test "smooth facing, FacingMode, RootMotionMode, LocomotionState.deriveWithProfile, and MovementAuthority" {
    // Smooth facing vs instant facing.
    const cur = [3]f32{ 0, 0, -1 };
    const tgt = [3]f32{ 1, 0, 0 };
    const instant = character.movement.updateFacing(cur, tgt, 0.0, 1.0 / 60.0);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), instant[0], 1e-4);

    const smooth = character.movement.updateFacing(cur, tgt, 1.0, 0.5);
    try std.testing.expect(smooth[0] > 0.1 and smooth[0] < 0.9);

    // RootMotionMode variants.
    const base_vel = [3]f32{ 2.0, -1.0, 0.0 };
    const rm = [3]f32{ 0.1, 0.2, 0.0 };
    const dt: f32 = 0.1;
    const disabled = character.movement.applyRootMotionWithMode(base_vel, rm, dt, .disabled);
    try std.testing.expectEqual(base_vel, disabled);
    const additive = character.movement.applyRootMotionWithMode(base_vel, rm, dt, .additive);
    try std.testing.expectApproxEqAbs(@as(f32, 3.0), additive[0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), additive[1], 1e-4);
    const ov_horiz = character.movement.applyRootMotionWithMode(base_vel, rm, dt, .override_horizontal);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), ov_horiz[0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), ov_horiz[1], 1e-4);
    const ov_trans = character.movement.applyRootMotionWithMode(base_vel, rm, dt, .override_translation);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), ov_trans[0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), ov_trans[1], 1e-4);

    // LocomotionState.deriveWithProfile uses profile walk/run midpoint.
    const custom_profile = character.CharacterProfile{ .max_walk_speed = 10.0, .max_run_speed = 20.0 };
    const fast_walk = character.CharacterMovementState{ .grounded = true, .speed = 11.0 };
    try std.testing.expectEqual(character.LocomotionState.walking, character.LocomotionState.deriveWithProfile(fast_walk, custom_profile));
    const fast_run = character.CharacterMovementState{ .grounded = true, .speed = 16.0 };
    try std.testing.expectEqual(character.LocomotionState.running, character.LocomotionState.deriveWithProfile(fast_run, custom_profile));

    // MovementAuthority arbitration.
    var intent = character.MovementIntent{ .direction = .{ 1, 0, 0 }, .authority = @intFromEnum(character.MovementAuthority.player) };
    try std.testing.expect(character.arbitrateIntent(&intent, .{ .direction = .{ 0, 0, 1 }, .authority = @intFromEnum(character.MovementAuthority.cutscene) }));
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), intent.direction[2], 1e-4);
    try std.testing.expect(!character.arbitrateIntent(&intent, .{ .direction = .{ -1, 0, 0 }, .authority = @intFromEnum(character.MovementAuthority.ai) }));
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), intent.direction[2], 1e-4);
}

test "backend update error propagation" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    var app = try setupApp(allocator, &mock);
    defer app.deinit();

    _ = try spawnCharacter(&app, .{ 0, 0.9, 0 }, .{});
    mock.fail_updates = true;
    try std.testing.expectError(error.BackendFailed, app.tick(1.0 / 60.0));
}

test "root motion fixed timestep consumption across mismatched frame rates with rotated facing" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    // Physics runs at 60 Hz, render/frame ticks run at 120 Hz.
    var app = engine.App.init(allocator, .{ .fixed_dt = 1.0 / 60.0 });
    defer app.deinit();
    try app.registerModule(scene.module());
    try app.registerModule(character.module());
    try app.initialize();

    const svc = app.resources.get(character.CharacterService).?;
    svc.setBackend(&mock, character.MockCharacterBackend.vtable());

    const profile = character.CharacterProfile{
        .facing_mode = .manual,
        .root_motion_mode = .override_horizontal,
    };
    const e = try spawnCharacter(&app, .{ 0, 0.9, 0 }, profile);
    // Face +X (90 degrees rotated from default -Z).
    app.world.get(e, character.CharacterMovementState).?.facing = .{ 1, 0, 0 };

    // Frame 1 at 120 Hz (1/120s): fixed_update does NOT run yet; delta must remain accumulated.
    app.world.get(e, character.MovementIntent).?.accumulateRootMotion(.{ 0, 0, -0.1 }, 0.0);
    try app.tick(1.0 / 120.0);
    try std.testing.expectApproxEqAbs(@as(f32, -0.1), app.world.getConst(e, character.MovementIntent).?.root_motion_delta[2], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), app.world.getConst(e, LocalTransform3D).?.translation[0], 1e-5);

    // Frame 2 at 120 Hz (1/120s): accumulates another 0.1m, then 1 fixed_update tick consumes 0.2m total!
    app.world.get(e, character.MovementIntent).?.accumulateRootMotion(.{ 0, 0, -0.1 }, 0.0);
    try app.tick(1.0 / 120.0);

    // Consumed exactly once: delta and yaw must be cleared.
    const post_intent = app.world.getConst(e, character.MovementIntent).?.*;
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), post_intent.root_motion_delta[2], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), post_intent.root_motion_yaw, 1e-6);

    // Local forward (-Z) rotated by facing (+X) -> displaced +0.2m along world +X, ~0 along Z.
    const t1 = app.world.getConst(e, LocalTransform3D).?.*;
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), t1.translation[0], 0.02);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), t1.translation[2], 0.02);

    // Next fixed tick with no new root motion must not re-apply previous delta.
    try app.tick(1.0 / 60.0);
    const t2 = app.world.getConst(e, LocalTransform3D).?.*;
    try std.testing.expectApproxEqAbs(t1.translation[0], t2.translation[0], 1e-4);
}

test "profile rebuild rollback preserves old controller, stance, and PoseHistory on failure" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    var app = try setupApp(allocator, &mock);
    defer app.deinit();

    const profile = character.CharacterProfile{
        .capsule_radius = 0.35,
        .capsule_half_height = 0.55,
        .crouch_half_height = 0.25,
    };
    const e = try spawnCharacter(&app, .{ 1.5, 0.9, -2.0 }, profile);
    try app.tick(1.0 / 60.0);

    // Crouch and verify stance.
    app.world.get(e, character.MovementIntent).?.crouch_requested = true;
    try app.tick(1.0 / 60.0);
    try std.testing.expectEqual(character.CharacterStance.crouching, app.world.getConst(e, character.CharacterMovementState).?.stance);

    const svc = app.resources.get(character.CharacterService).?;
    const old_handle = svc.getHandle(e).?;
    const old_hist = svc.getPoseHistory(e).?;
    try std.testing.expectEqual(@as(f32, 0.25), mock.bodies.get(old_handle).?.half_height);

    // Trigger profile rebuild while backend creation fails.
    mock.fail_creates = true;
    app.world.get(e, character.CharacterController).?.profile.capsule_radius = 0.45;
    try app.tick(1.0 / 60.0);

    // Old controller, handle, crouch stance, and PoseHistory must all be preserved.
    try std.testing.expectEqual(old_handle, svc.getHandle(e).?);
    try std.testing.expectEqual(old_handle, app.world.getConst(e, character.CharacterController).?.runtime_handle.?);
    try std.testing.expectEqual(@as(usize, 1), mock.activeCount());
    try std.testing.expectEqual(@as(f32, 0.25), mock.bodies.get(old_handle).?.half_height);
    try std.testing.expectEqual(character.CharacterStance.crouching, app.world.getConst(e, character.CharacterMovementState).?.stance);
    const preserved_hist = svc.getPoseHistory(e).?;
    try std.testing.expect(preserved_hist.initialized);
    try std.testing.expectApproxEqAbs(old_hist.curr_pos[0], preserved_hist.curr_pos[0], 1e-4);

    // Even if backend recovers, it must NOT retry infinitely until cc.profile changes again.
    mock.fail_creates = false;
    try app.tick(1.0 / 60.0);
    try std.testing.expectEqual(old_handle, svc.getHandle(e).?);

    // Once cc.profile changes again, it rebuilds to a new handle and preserves crouch stance!
    app.world.get(e, character.CharacterController).?.profile.capsule_radius = 0.50;
    try app.tick(1.0 / 60.0);
    const new_handle = svc.getHandle(e).?;
    try std.testing.expect(new_handle != old_handle);
    try std.testing.expectEqual(@as(usize, 1), mock.activeCount());
    try std.testing.expectEqual(@as(f32, 0.50), mock.bodies.get(new_handle).?.radius);
    try std.testing.expectEqual(@as(f32, 0.25), mock.bodies.get(new_handle).?.half_height);
    try std.testing.expectEqual(character.CharacterStance.crouching, app.world.getConst(e, character.CharacterMovementState).?.stance);
}

test "external CharacterService is preserved when owns_service is false" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    var app = engine.App.init(allocator, .{ .fixed_dt = 1.0 / 60.0 });
    defer app.deinit();

    var ext_svc = character.CharacterService.init(allocator);
    ext_svc.setBackend(&mock, character.MockCharacterBackend.vtable());
    try app.resources.insert(character.CharacterService, ext_svc);

    try app.registerModule(scene.module());
    try app.registerModule(character.module());
    try app.initialize();

    _ = try spawnCharacter(&app, .{ 0, 0.9, 0 }, .{});
    try app.tick(1.0 / 60.0);
    try std.testing.expectEqual(@as(usize, 1), mock.activeCount());

    // Shutdown stops modules (stopModule), which must NOT clear or remove the external CharacterService.
    app.shutdown();
    const preserved = app.resources.get(character.CharacterService);
    try std.testing.expect(preserved != null);
    try std.testing.expect(preserved.?.hasBackend());
    try std.testing.expectEqual(@as(usize, 1), mock.activeCount());
    try std.testing.expect((app.services.getService("engine.character.controller", 1) catch null) == null);
}

test "P1-11: applied_profile stays consistent with backend and avoids infinite retries on rebuild failure" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    var app = try setupApp(allocator, &mock);
    defer app.deinit();

    const initial_profile = character.CharacterProfile{
        .capsule_radius = 0.35,
        .max_walk_speed = 4.0,
        .acceleration = 100.0,
    };
    const e = try spawnCharacter(&app, .{ 0, 0.9, 0 }, initial_profile);
    try app.tick(1.0 / 60.0);

    const svc = app.resources.get(character.CharacterService).?;
    const old_handle = svc.getHandle(e).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.35), svc.getAppliedProfile(e).?.capsule_radius, 1e-5);
    try std.testing.expect(!app.world.getConst(e, character.CharacterMovementState).?.profile_rebuild_failed);

    // Request a new profile with larger radius and higher walk speed while backend creation fails.
    mock.fail_creates = true;
    app.world.get(e, character.CharacterController).?.profile = .{
        .capsule_radius = 0.60,
        .max_walk_speed = 12.0,
        .acceleration = 100.0,
    };
    try app.tick(1.0 / 60.0);

    // Must emit profile_rebuild_failed once and keep applied_profile at initial_profile.
    var saw_fail_event = false;
    for (svc.events.items) |ev| {
        if (std.meta.eql(ev.entity, e) and ev.kind == .profile_rebuild_failed) {
            saw_fail_event = true;
        }
    }
    try std.testing.expect(saw_fail_event);
    try std.testing.expectEqual(old_handle, svc.getHandle(e).?);
    try std.testing.expectApproxEqAbs(@as(f32, 0.35), svc.getAppliedProfile(e).?.capsule_radius, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), svc.getAppliedProfile(e).?.max_walk_speed, 1e-5);
    try std.testing.expect(app.world.getConst(e, character.CharacterMovementState).?.profile_rebuild_failed);
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), app.world.getConst(e, character.CharacterMovementState).?.applied_profile.max_walk_speed, 1e-5);

    // Movement must still use applied_profile (max_walk_speed = 4.0, not 12.0).
    app.world.get(e, character.MovementIntent).?.direction = .{ 1, 0, 0 };
    for (0..10) |_| {
        try app.tick(1.0 / 60.0);
        // Must not re-emit profile_rebuild_failed on subsequent ticks with unchanged cc.profile.
        for (svc.events.items) |ev| {
            try std.testing.expect(ev.kind != .profile_rebuild_failed);
        }
    }
    const state = app.world.getConst(e, character.CharacterMovementState).?.*;
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), state.speed, 0.05);

    // Changing cc.profile again when backend is healthy succeeds and updates applied_profile.
    mock.fail_creates = false;
    app.world.get(e, character.CharacterController).?.profile.capsule_radius = 0.45;
    try app.tick(1.0 / 60.0);

    try std.testing.expect(svc.getHandle(e).? != old_handle);
    try std.testing.expect(!app.world.getConst(e, character.CharacterMovementState).?.profile_rebuild_failed);
    try std.testing.expectApproxEqAbs(@as(f32, 0.45), svc.getAppliedProfile(e).?.capsule_radius, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 12.0), app.world.getConst(e, character.CharacterMovementState).?.applied_profile.max_walk_speed, 1e-5);
}

fn runAnimatorRootMotionAtFps(allocator: std.mem.Allocator, fps: f64) !f32 {
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    var app = engine.App.init(allocator, .{ .fixed_dt = 1.0 / 60.0 });
    defer app.deinit();

    try app.registerModule(scene.module());
    try app.registerModule(animation.module());
    try app.registerModule(character.module());
    try app.initialize();

    const svc = app.resources.get(character.CharacterService).?;
    svc.setBackend(&mock, character.MockCharacterBackend.vtable());
    const anim_svc = app.resources.get(animation.AnimationService).?;

    const root_target = animation.targetIdFromName("Root");
    var clip = try animation.AnimationClip.init(allocator, 1.0, "root_walk");
    errdefer clip.deinit();
    try clip.addVec3Track(root_target, .translation, &.{ 0.0, 1.0 }, &.{
        .{ 0.0, 0.0, 0.0 },
        .{ 0.0, 0.0, -6.0 },
    }, .linear);
    const clip_id = try anim_svc.registerClip(clip);
    const states = [_]animation.AnimationState{
        .{ .id = 1, .name = "walk", .kind = .{ .clip = clip_id }, .looping = false },
    };
    const sm = [_]animation.AnimationStateMachine{.{
        .states = &states,
        .transitions = &.{},
        .initial_state_id = 1,
    }};
    const ctrl_id = try anim_svc.registerController(.{
        .name = "root_motion_ctrl",
        .state_machines = &sm,
    });

    const char_ent = try spawnCharacter(&app, .{ 0, 0.9, 0 }, .{
        .root_motion_mode = .override_horizontal,
    });
    const root_bone = try app.world.spawn();
    try app.world.set(root_bone, scene.incremental.LocalTransform3D, .{});
    try app.world.set(root_bone, animation.AnimationTarget, .{ .player = char_ent, .id = root_target });
    try scene.graph.reparent(&app.world, root_bone, char_ent, .{});

    try app.world.set(char_ent, animation.Animator, .{
        .controller_id = ctrl_id,
        .root_bone_target = root_target,
    });

    // Initial paused tick binds the controller and initializes the root extractor baseline at t=0.
    app.world.get(char_ent, animation.Animator).?.paused = true;
    try app.tick(1.0 / 60.0);
    app.world.get(char_ent, animation.Animator).?.paused = false;

    const frame_count: usize = @intFromFloat(@round(fps));
    const frame_dt: f64 = 1.0 / fps;
    for (0..frame_count) |_| {
        try app.tick(frame_dt);
    }

    // Pause animator and step one final fixed tick to flush the last update's accumulated root motion.
    app.world.get(char_ent, animation.Animator).?.paused = true;
    try app.tick(1.0 / 60.0);

    return app.world.getConst(char_ent, LocalTransform3D).?.translation[2];
}

test "P1-10: Animator root motion transfers cleanly across 30, 60, and 144 FPS vs 60 Hz fixed_update" {
    const allocator = std.testing.allocator;
    const z_30 = try runAnimatorRootMotionAtFps(allocator, 30.0);
    const z_60 = try runAnimatorRootMotionAtFps(allocator, 60.0);
    const z_144 = try runAnimatorRootMotionAtFps(allocator, 144.0);

    try std.testing.expectApproxEqAbs(@as(f32, -6.0), z_30, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, -6.0), z_60, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, -6.0), z_144, 0.05);
}
