//! Character controller ECS components, state enums, and events.
//!
//! Pure data definitions with no backend or physics-engine coupling.

const std = @import("std");
const engine = @import("engine");

/// Controls how per-tick root-motion displacement is combined with character velocity.
pub const RootMotionMode = enum(u8) {
    disabled = 0,
    additive = 1,
    override_horizontal = 2,
    override_translation = 3,
};

/// Controls how the character's facing direction is updated each tick.
pub const FacingMode = enum(u8) {
    movement_direction = 0,
    target_direction = 1,
    manual = 2,
};

/// Standard authority priority levels for `MovementIntent` arbitration.
pub const MovementAuthority = enum(u8) {
    player = 0,
    ai = 1,
    cutscene = 2,
    system = 3,
};

/// Tuning profile describing a character's physical dimensions and movement parameters.
pub const CharacterProfile = struct {
    /// Capsule collider radius in meters.
    capsule_radius: f32 = 0.35,
    /// Half-height of the cylindrical capsule segment when standing (meters).
    capsule_half_height: f32 = 0.55,
    /// Half-height of the cylindrical capsule segment when crouching (meters).
    crouch_half_height: f32 = 0.25,
    /// Maximum horizontal walking speed in meters per second.
    max_walk_speed: f32 = 4.0,
    /// Maximum horizontal running speed in meters per second.
    max_run_speed: f32 = 7.0,
    /// Ground horizontal acceleration in m/s^2.
    acceleration: f32 = 25.0,
    /// Ground horizontal deceleration (braking) in m/s^2 when no direction is requested.
    braking: f32 = 30.0,
    /// Airborne horizontal acceleration in m/s^2.
    air_acceleration: f32 = 8.0,
    /// Maximum walkable slope angle in radians.
    max_slope_angle_rad: f32 = std.math.degreesToRadians(50.0),
    /// Maximum stair/step-up height in meters.
    step_height: f32 = 0.4,
    /// Downward gravity magnitude in m/s^2 (positive value; applied along -Y).
    gravity: f32 = 20.0,
    /// Initial upward vertical velocity on jump in m/s.
    jump_speed: f32 = 7.5,
    /// Collision layer bitmask used by the backend.
    collision_layer: u32 = 1,
    /// Collision filter mask used by the backend to select colliding bodies.
    collision_mask: u32 = 0xFFFF_FFFF,
    /// Maximum angular turn rate in radians per second (`0` = instant).
    turn_speed_rad_s: f32 = 12.0,
    /// Controls how the character's facing direction is updated each tick.
    facing_mode: FacingMode = .movement_direction,
    /// Controls how per-tick root-motion displacement is applied.
    root_motion_mode: RootMotionMode = .additive,
    /// Maximum force/strength used when pushing dynamic bodies.
    push_strength: f32 = 100.0,

    /// Returns the total standing height (2 * half_height + 2 * radius).
    pub fn standingHeight(self: CharacterProfile) f32 {
        return 2.0 * (self.capsule_half_height + self.capsule_radius);
    }

    /// Returns the total crouching height (2 * crouch_half_height + 2 * radius).
    pub fn crouchingHeight(self: CharacterProfile) f32 {
        return 2.0 * (self.crouch_half_height + self.capsule_radius);
    }

    /// Returns the capsule half-height for the given stance.
    pub fn halfHeightForStance(self: CharacterProfile, stance: CharacterStance) f32 {
        return switch (stance) {
            .standing => self.capsule_half_height,
            .crouching => self.crouch_half_height,
        };
    }
};

/// Current vertical posture of a character.
pub const CharacterStance = enum(u8) {
    standing = 0,
    crouching = 1,
};

/// Ground support classification reported by the character backend.
pub const GroundState = enum(u8) {
    on_ground = 0,
    on_steep_ground = 1,
    not_supported = 2,
    in_air = 3,
};

/// Per-entity movement intent written by input, AI, or cutscene systems and consumed by simulation.
pub const MovementIntent = struct {
    /// Desired horizontal movement direction in world XZ space (need not be normalized).
    direction: [3]f32 = .{ 0, 0, 0 },
    /// Analog speed multiplier clamped to `[0, 1]`.
    speed_scale: f32 = 1.0,
    /// Whether the character requests running speed instead of walking speed.
    run: bool = false,
    /// Edge-triggered jump request; cleared after being consumed in a fixed tick.
    jump_requested: bool = false,
    /// Level-triggered crouch request; true while the character wants to crouch.
    crouch_requested: bool = false,
    /// Optional per-tick local-space root-motion displacement delta; accumulated and cleared once per fixed tick.
    root_motion_delta: [3]f32 = .{ 0, 0, 0 },
    /// Desired horizontal facing target direction when `facing_mode == .target_direction`.
    facing_target: [3]f32 = .{ 0, 0, -1 },
    /// Optional per-tick root-motion yaw delta in radians; accumulated and cleared once per fixed tick.
    root_motion_yaw: f32 = 0.0,
    /// Authority/priority channel (e.g. 0 = player, 1 = AI, 2 = cutscene).
    authority: u8 = 0,

    /// Accumulates per-frame local-space root-motion displacement and yaw delta for consumption
    /// on the next fixed-timestep simulation tick. Non-finite values are ignored.
    pub fn accumulateRootMotion(self: *MovementIntent, delta: [3]f32, yaw: f32) void {
        if (std.math.isFinite(delta[0])) self.root_motion_delta[0] += delta[0];
        if (std.math.isFinite(delta[1])) self.root_motion_delta[1] += delta[1];
        if (std.math.isFinite(delta[2])) self.root_motion_delta[2] += delta[2];
        if (std.math.isFinite(yaw)) self.root_motion_yaw += yaw;
    }
};

/// Arbitrates between `current` and `candidate` movement intents so higher `authority` wins.
/// Replaces `current.*` when `candidate.authority > current.authority`.
/// When `candidate.authority == current.authority`, preserves unconsumed `jump_requested`,
/// `root_motion_delta`, and `root_motion_yaw` from `current` while updating continuous fields.
pub fn arbitrateIntent(current: *MovementIntent, candidate: MovementIntent) bool {
    if (candidate.authority < current.authority) return false;
    if (candidate.authority == current.authority) {
        const prev_jump = current.jump_requested;
        const prev_rm_delta = current.root_motion_delta;
        const prev_rm_yaw = current.root_motion_yaw;
        current.* = candidate;
        current.jump_requested = prev_jump or candidate.jump_requested;
        current.accumulateRootMotion(prev_rm_delta, prev_rm_yaw);
        return true;
    }
    current.* = candidate;
    return true;
}

/// Component attaching a character controller instance to an entity.
pub const CharacterController = struct {
    /// Movement and shape tuning parameters.
    profile: CharacterProfile = .{},
    /// Opaque runtime handle assigned by `CharacterService` when created on the backend.
    runtime_handle: ?u64 = null,
    /// Whether this controller is actively simulated.
    active: bool = true,
    /// Optional explicit entity holding the `animation.Animator` for root motion.
    /// When set, `syncAnimatorRootMotionSystem` checks this entity first before
    /// falling back to a depth-first search of the character's child hierarchy.
    animator_entity: ?engine.EntityHandle = null,
    /// When `true`, root motion is expected to be synced in fixed update rather than
    /// the variable-rate frame update.
    root_motion_in_fixed_update: bool = false,
};

/// Output kinematic and grounding state published each fixed tick.
pub const CharacterMovementState = struct {
    /// Current world-space linear velocity in m/s.
    velocity: [3]f32 = .{ 0, 0, 0 },
    /// Convenience flag: true when `ground_state == .on_ground`.
    grounded: bool = false,
    /// Detailed ground support classification.
    ground_state: GroundState = .in_air,
    /// World-space surface normal of the supporting ground.
    ground_normal: [3]f32 = .{ 0, 1, 0 },
    /// World-space linear velocity of the supporting ground (e.g. moving platform).
    ground_velocity: [3]f32 = .{ 0, 0, 0 },
    /// Active posture after clearance checks.
    stance: CharacterStance = .standing,
    /// Normalized horizontal facing direction in XZ.
    facing: [3]f32 = .{ 0, 0, -1 },
    /// True if horizontal motion was obstructed by a wall/obstacle during the last step.
    blocked: bool = false,
    /// Horizontal speed magnitude (relative to ground) in m/s.
    speed: f32 = 0.0,
    /// The profile currently active on the backend (distinct from requested `CharacterController.profile` if a rebuild failed).
    applied_profile: CharacterProfile = .{},
    /// True if the most recent requested profile rebuild failed on the backend.
    profile_rebuild_failed: bool = false,
};

/// High-level locomotion state derived from `CharacterMovementState` for animation/audio graphs.
pub const LocomotionState = enum(u8) {
    idle = 0,
    walking = 1,
    running = 2,
    jumping = 3,
    falling = 4,
    crouching = 5,

    /// Derives a high-level locomotion state from the current `CharacterMovementState`.
    pub fn derive(state: CharacterMovementState) LocomotionState {
        return deriveWithProfile(state, .{});
    }

    /// Derives a high-level locomotion state using `profile` walk/run speed thresholds.
    pub fn deriveWithProfile(state: CharacterMovementState, profile: CharacterProfile) LocomotionState {
        if (!state.grounded) {
            return if (state.velocity[1] > 0.1) .jumping else .falling;
        }
        if (state.stance == .crouching) {
            return .crouching;
        }
        if (state.speed < 0.05) {
            return .idle;
        }
        const run_threshold = (profile.max_walk_speed + profile.max_run_speed) * 0.5;
        if (state.speed > run_threshold) {
            return .running;
        }
        return .walking;
    }
};

/// Classification of edge-triggered character lifecycle/movement events.
pub const CharacterEventKind = enum(u8) {
    landed = 0,
    left_ground = 1,
    blocked = 2,
    stance_changed = 3,
    profile_rebuild_failed = 4,
};

/// Edge-triggered event emitted when a character changes grounding, stance, or hits an obstacle.
pub const CharacterEvent = struct {
    entity: engine.EntityHandle,
    kind: CharacterEventKind,
    stance: CharacterStance,
};

/// One-shot component requesting an immediate teleport of a character controller.
/// Removed automatically after being processed in the fixed-update simulation.
pub const CharacterTeleportRequest = struct {
    /// Target world-space position.
    position: [3]f32,
    /// Whether to zero the character's linear velocity on teleport.
    reset_velocity: bool = true,
};

test "arbitrateIntent preserves unconsumed jump and root motion at equal authority" {
    var current = MovementIntent{
        .direction = .{ 1, 0, 0 },
        .jump_requested = true,
        .root_motion_delta = .{ 0.25, 0.0, 0.5 },
        .root_motion_yaw = 0.1,
        .authority = 1,
    };
    const candidate = MovementIntent{
        .direction = .{ 0, 0, -1 },
        .jump_requested = false,
        .root_motion_delta = .{ 0.1, 0.0, 0.0 },
        .root_motion_yaw = 0.05,
        .authority = 1,
    };
    try std.testing.expect(arbitrateIntent(&current, candidate));
    try std.testing.expectEqual([3]f32{ 0, 0, -1 }, current.direction);
    try std.testing.expect(current.jump_requested);
    try std.testing.expectApproxEqAbs(@as(f32, 0.35), current.root_motion_delta[0], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), current.root_motion_delta[2], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.15), current.root_motion_yaw, 1e-6);

    // Higher authority overrides completely.
    const cutscene = MovementIntent{
        .direction = .{ 0, 0, 0 },
        .jump_requested = false,
        .authority = 2,
    };
    try std.testing.expect(arbitrateIntent(&current, cutscene));
    try std.testing.expect(!current.jump_requested);
    try std.testing.expectEqual([3]f32{ 0, 0, 0 }, current.root_motion_delta);
    try std.testing.expectEqual(@as(f32, 0.0), current.root_motion_yaw);
}

test "CharacterController defaults animator_entity and root_motion_in_fixed_update" {
    const cc = CharacterController{};
    try std.testing.expect(cc.animator_entity == null);
    try std.testing.expect(!cc.root_motion_in_fixed_update);
}
