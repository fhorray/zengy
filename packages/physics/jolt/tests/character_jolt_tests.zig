//! Integration tests for `official.character` + `JoltCharacterAdapter` + `JoltBackend`.

const std = @import("std");
const engine = @import("engine");
const scene = @import("zengy").scene.graph;
const physics = @import("physics");
const physics_jolt = @import("physics_jolt");
const character = @import("character");

const LocalTransform3D = scene.incremental.LocalTransform3D;
const Adapter = character.JoltCharacterAdapter(physics_jolt);

const JoltRig = struct {
    jolt: physics_jolt.JoltBackend,
    adapter: Adapter,
    app: engine.App,

    fn init(allocator: std.mem.Allocator) !*JoltRig {
        const self = try allocator.create(JoltRig);
        errdefer allocator.destroy(self);

        self.jolt = try physics_jolt.JoltBackend.init();
        errdefer self.jolt.deinit();

        self.app = engine.App.init(allocator, .{ .fixed_dt = 1.0 / 60.0 });
        errdefer self.app.deinit();

        try self.app.registerModule(physics.module());
        try self.app.registerModule(character.module());
        try self.app.initialize();

        const phys_svc = self.app.resources.get(physics.PhysicsService).?;
        try self.jolt.attachTo(phys_svc);

        const ext = phys_svc.getExtension(
            physics_jolt.CharacterExtension,
            physics_jolt.CHARACTER_EXTENSION_NAME,
            physics_jolt.CHARACTER_EXTENSION_VERSION,
        ) orelse return error.MissingPhysicsBackend;

        self.adapter = try Adapter.init(allocator, ext);
        errdefer self.adapter.deinit();

        const char_svc = self.app.resources.get(character.CharacterService).?;
        char_svc.setBackend(&self.adapter, Adapter.vtable());
        return self;
    }

    fn deinit(self: *JoltRig, allocator: std.mem.Allocator) void {
        if (self.app.resources.get(character.CharacterService)) |char_svc| {
            char_svc.clearBackend();
        }
        self.app.deinit();
        self.adapter.deinit();
        self.jolt.deinit();
        allocator.destroy(self);
    }
};

fn spawnStaticBox(
    app: *engine.App,
    pos: [3]f32,
    rot: [4]f32,
    half_extents: [3]f32,
    layers: physics.CollisionLayers,
) !engine.EntityHandle {
    const e = try app.world.spawn();
    try app.world.set(e, LocalTransform3D, .{ .translation = pos, .rotation = rot });
    try app.world.set(e, physics.RigidBody, .{ .body_type = .static });
    try app.world.set(e, physics.Collider, .{ .shape = .{ .box = .{
        .half_x = half_extents[0],
        .half_y = half_extents[1],
        .half_z = half_extents[2],
    } } });
    try app.world.set(e, physics.CollisionLayers, layers);
    return e;
}

fn spawnCharacter(app: *engine.App, pos: [3]f32, profile: character.CharacterProfile) !engine.EntityHandle {
    const e = try app.world.spawn();
    try app.world.set(e, LocalTransform3D, .{ .translation = pos });
    try app.world.set(e, character.CharacterController, .{ .profile = profile });
    try app.world.set(e, character.MovementIntent, .{});
    try app.world.set(e, character.CharacterMovementState, .{});
    return e;
}

fn quatFromAxisZ(angle_rad: f32) [4]f32 {
    const half = angle_rad * 0.5;
    return .{ 0.0, 0.0, @sin(half), @cos(half) };
}

test "Jolt character grounding on static floor" {
    const allocator = std.testing.allocator;
    const rig = try JoltRig.init(allocator);
    defer rig.deinit(allocator);

    // Floor top at y = 0.0.
    _ = try spawnStaticBox(&rig.app, .{ 0, -0.5, 0 }, .{ 0, 0, 0, 1 }, .{ 20, 0.5, 20 }, .{});
    const ch = try spawnCharacter(&rig.app, .{ 0, 2.0, 0 }, .{});

    var landed = false;
    for (0..120) |_| {
        try rig.app.tick(1.0 / 60.0);
        const state = rig.app.world.getConst(ch, character.CharacterMovementState).?.*;
        if (state.grounded and state.ground_state == .on_ground) {
            landed = true;
            break;
        }
    }
    try std.testing.expect(landed);
    const t = rig.app.world.getConst(ch, LocalTransform3D).?.*;
    // Standing capsule half_height=0.55, radius=0.35 -> center at y ~ 0.90.
    try std.testing.expectApproxEqAbs(@as(f32, 0.90), t.translation[1], 0.05);
}

test "Jolt character walkable slope vs steep slope" {
    const allocator = std.testing.allocator;
    const rig = try JoltRig.init(allocator);
    defer rig.deinit(allocator);

    // Flat floor at y = 0.
    _ = try spawnStaticBox(&rig.app, .{ 0, -0.5, 0 }, .{ 0, 0, 0, 1 }, .{ 30, 0.5, 30 }, .{});

    // Walkable 25-degree ramp tilted upward along +X.
    const walkable_angle = std.math.degreesToRadians(25.0);
    _ = try spawnStaticBox(&rig.app, .{ 4.0, 0.5, 0 }, quatFromAxisZ(walkable_angle), .{ 4.0, 0.25, 3.0 }, .{});

    // Steep 70-degree ramp at z = 10.
    const steep_angle = std.math.degreesToRadians(70.0);
    _ = try spawnStaticBox(&rig.app, .{ 0.0, 2.0, 10.0 }, quatFromAxisZ(steep_angle), .{ 4.0, 0.25, 3.0 }, .{});

    const profile = character.CharacterProfile{
        .max_slope_angle_rad = std.math.degreesToRadians(50.0),
        .max_walk_speed = 5.0,
        .acceleration = 40.0,
    };

    // Character 1 walks onto the 25-degree ramp.
    const c_walk = try spawnCharacter(&rig.app, .{ 0.5, 0.9, 0 }, profile);
    rig.app.world.get(c_walk, character.MovementIntent).?.direction = .{ 1, 0, 0 };

    // Character 2 is placed on the 70-degree steep slope and checked while on the slope.
    const c_steep = try spawnCharacter(&rig.app, .{ 0.0, 3.2, 10.0 }, profile);

    for (0..10) |_| {
        try rig.app.tick(1.0 / 60.0);
    }
    const steep_state = rig.app.world.getConst(c_steep, character.CharacterMovementState).?.*;
    try std.testing.expect(!steep_state.grounded);

    for (0..35) |_| {
        try rig.app.tick(1.0 / 60.0);
    }

    const walk_t = rig.app.world.getConst(c_walk, LocalTransform3D).?.*;
    const walk_state = rig.app.world.getConst(c_walk, character.CharacterMovementState).?.*;
    try std.testing.expect(walk_state.grounded);
    try std.testing.expect(walk_t.translation[1] > 1.0);
}

test "Jolt character climbs stairs within step_height" {
    const allocator = std.testing.allocator;
    const rig = try JoltRig.init(allocator);
    defer rig.deinit(allocator);

    // Base floor at y = 0.
    _ = try spawnStaticBox(&rig.app, .{ 0, -0.5, 0 }, .{ 0, 0, 0, 1 }, .{ 20, 0.5, 20 }, .{});
    // Step of height 0.25m starting at x = 1.5.
    _ = try spawnStaticBox(&rig.app, .{ 3.5, 0.125, 0 }, .{ 0, 0, 0, 1 }, .{ 2.0, 0.125, 3.0 }, .{});

    const ch = try spawnCharacter(&rig.app, .{ 0.0, 0.9, 0 }, .{
        .step_height = 0.4,
        .max_walk_speed = 4.0,
        .acceleration = 40.0,
    });
    rig.app.world.get(ch, character.MovementIntent).?.direction = .{ 1, 0, 0 };

    for (0..90) |_| {
        try rig.app.tick(1.0 / 60.0);
    }

    const t = rig.app.world.getConst(ch, LocalTransform3D).?.*;
    const state = rig.app.world.getConst(ch, character.CharacterMovementState).?.*;
    try std.testing.expect(state.grounded);
    try std.testing.expect(t.translation[0] > 2.0);
    // Standing center on top of 0.25m step is 0.25 + 0.90 = 1.15m.
    try std.testing.expectApproxEqAbs(@as(f32, 1.15), t.translation[1], 0.08);
}

test "Jolt character rides moving kinematic platform" {
    const allocator = std.testing.allocator;
    const rig = try JoltRig.init(allocator);
    defer rig.deinit(allocator);

    // Kinematic platform top at y = 0.0.
    const plat = try rig.app.world.spawn();
    try rig.app.world.set(plat, LocalTransform3D, .{ .translation = .{ 0, -0.5, 0 } });
    try rig.app.world.set(plat, physics.RigidBody, .{ .body_type = .kinematic });
    try rig.app.world.set(plat, physics.Collider, .{ .shape = .{ .box = .{ .half_x = 4, .half_y = 0.5, .half_z = 4 } } });

    const ch = try spawnCharacter(&rig.app, .{ 0, 0.9, 0 }, .{});

    // Settle on platform first.
    for (0..5) |_| {
        try rig.app.tick(1.0 / 60.0);
    }
    const start_x = rig.app.world.getConst(ch, LocalTransform3D).?.translation[0];

    // Move platform at +2.0 m/s in X for 30 ticks (0.5s -> +1.0m).
    const dt: f32 = 1.0 / 60.0;
    for (0..30) |_| {
        rig.app.world.get(plat, LocalTransform3D).?.translation[0] += 2.0 * dt;
        try rig.app.tick(dt);
    }

    const end_x = rig.app.world.getConst(ch, LocalTransform3D).?.translation[0];
    try std.testing.expect(end_x - start_x > 0.7);
    const state = rig.app.world.getConst(ch, character.CharacterMovementState).?.*;
    try std.testing.expect(state.grounded);
}

test "Jolt character crouch with and without ceiling keeps feet planted" {
    const allocator = std.testing.allocator;
    const rig = try JoltRig.init(allocator);
    defer rig.deinit(allocator);

    // Floor at y = 0.
    _ = try spawnStaticBox(&rig.app, .{ 0, -0.5, 0 }, .{ 0, 0, 0, 1 }, .{ 20, 0.5, 20 }, .{});

    const profile = character.CharacterProfile{
        .capsule_radius = 0.35,
        .capsule_half_height = 0.55, // standing center = 0.90, total = 1.80
        .crouch_half_height = 0.25, // crouching center = 0.60, total = 1.20
    };
    const ch = try spawnCharacter(&rig.app, .{ 0, 0.90, 0 }, profile);
    for (0..5) |_| {
        try rig.app.tick(1.0 / 60.0);
    }

    // Crouch down: center drops to ~0.60, feet stay at 0.0 (2 ticks for visual interpolation to settle).
    rig.app.world.get(ch, character.MovementIntent).?.crouch_requested = true;
    try rig.app.tick(1.0 / 60.0);
    try rig.app.tick(1.0 / 60.0);
    try std.testing.expectEqual(character.CharacterStance.crouching, rig.app.world.getConst(ch, character.CharacterMovementState).?.stance);
    const crouch_y = rig.app.world.getConst(ch, LocalTransform3D).?.translation[1];
    try std.testing.expectApproxEqAbs(@as(f32, 0.60), crouch_y, 0.05);

    // Spawn low ceiling with bottom at y = 1.40 (blocks standing 1.80m).
    const ceiling = try spawnStaticBox(&rig.app, .{ 0, 1.65, 0 }, .{ 0, 0, 0, 1 }, .{ 2.0, 0.25, 2.0 }, .{});
    // Step once so Jolt registers the new static ceiling body.
    try rig.app.tick(1.0 / 60.0);

    // Try to stand up under low ceiling -> must remain crouching with feet planted.
    rig.app.world.get(ch, character.MovementIntent).?.crouch_requested = false;
    try rig.app.tick(1.0 / 60.0);
    try rig.app.tick(1.0 / 60.0);
    try std.testing.expectEqual(character.CharacterStance.crouching, rig.app.world.getConst(ch, character.CharacterMovementState).?.stance);
    const blocked_y = rig.app.world.getConst(ch, LocalTransform3D).?.translation[1];
    try std.testing.expectApproxEqAbs(@as(f32, 0.60), blocked_y, 0.05);

    // Remove ceiling -> character stands back up with feet planted at 0.0 (center at 0.90).
    _ = try rig.app.world.despawn(ceiling);
    try rig.app.tick(1.0 / 60.0);
    try rig.app.tick(1.0 / 60.0);
    try rig.app.tick(1.0 / 60.0);
    try std.testing.expectEqual(character.CharacterStance.standing, rig.app.world.getConst(ch, character.CharacterMovementState).?.stance);
    const stand_y = rig.app.world.getConst(ch, LocalTransform3D).?.translation[1];
    try std.testing.expectApproxEqAbs(@as(f32, 0.90), stand_y, 0.05);
}

test "Jolt character collision layer filtering" {
    const allocator = std.testing.allocator;
    const rig = try JoltRig.init(allocator);
    defer rig.deinit(allocator);

    // Floor collides with everything.
    _ = try spawnStaticBox(&rig.app, .{ 0, -0.5, 0 }, .{ 0, 0, 0, 1 }, .{ 20, 0.5, 20 }, .{ .memberships = 0xFFFF_FFFF, .filters = 0xFFFF_FFFF });
    // Wall at x = 2.0 on layer 0b0010 only.
    _ = try spawnStaticBox(&rig.app, .{ 2.0, 1.0, 0 }, .{ 0, 0, 0, 1 }, .{ 0.25, 1.0, 10.0 }, .{ .memberships = 0b0010, .filters = 0b0010 });

    // Character A on layer 0b0001 (does not match wall's 0b0010) -> passes through wall.
    const ch_pass = try spawnCharacter(&rig.app, .{ 0, 0.9, -2.0 }, .{
        .collision_layer = 0b0001,
        .collision_mask = 0b0001,
        .max_walk_speed = 6.0,
        .acceleration = 60.0,
    });
    rig.app.world.get(ch_pass, character.MovementIntent).?.direction = .{ 1, 0, 0 };

    // Character B on layer 0b0010 (matches wall's 0b0010) -> blocked by wall.
    const ch_block = try spawnCharacter(&rig.app, .{ 0, 0.9, 2.0 }, .{
        .collision_layer = 0b0010,
        .collision_mask = 0b0010,
        .max_walk_speed = 6.0,
        .acceleration = 60.0,
    });
    rig.app.world.get(ch_block, character.MovementIntent).?.direction = .{ 1, 0, 0 };

    for (0..60) |_| {
        try rig.app.tick(1.0 / 60.0);
    }

    const pass_x = rig.app.world.getConst(ch_pass, LocalTransform3D).?.translation[0];
    const block_x = rig.app.world.getConst(ch_block, LocalTransform3D).?.translation[0];
    try std.testing.expect(pass_x > 3.0);
    try std.testing.expect(block_x < 1.8);
}

test "Jolt character backend replacement with MockCharacterBackend" {
    const allocator = std.testing.allocator;
    var mock = character.MockCharacterBackend.init(allocator);
    defer mock.deinit();

    const rig = try JoltRig.init(allocator);
    defer rig.deinit(allocator);

    _ = try spawnStaticBox(&rig.app, .{ 0, -0.5, 0 }, .{ 0, 0, 0, 1 }, .{ 20, 0.5, 20 }, .{});
    const ch = try spawnCharacter(&rig.app, .{ 1.0, 0.9, 0.0 }, .{});
    try rig.app.tick(1.0 / 60.0);
    try std.testing.expectEqual(@as(usize, 1), rig.adapter.controllers.count());

    const char_svc = rig.app.resources.get(character.CharacterService).?;
    char_svc.setBackend(&mock, character.MockCharacterBackend.vtable());
    try std.testing.expectEqual(@as(usize, 0), rig.adapter.controllers.count());
    try std.testing.expectEqual(@as(usize, 0), mock.activeCount());

    try rig.app.tick(1.0 / 60.0);
    try std.testing.expectEqual(@as(usize, 1), mock.activeCount());
    try std.testing.expect(rig.app.world.getConst(ch, character.CharacterController).?.runtime_handle != null);
}
