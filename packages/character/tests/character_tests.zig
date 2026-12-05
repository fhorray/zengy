//! Headless unit and integration tests for `official.character` using `MockCharacterBackend`.

const std = @import("std");
const engine = @import("engine");
const scene = @import("scene");
const character = @import("character");

const LocalTransform3D = scene.incremental.LocalTransform3D;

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
