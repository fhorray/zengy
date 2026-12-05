//! Character controller ECS components, state enums, and events.
//!
//! Pure data definitions with no backend or physics-engine coupling.

const std = @import("std");
const engine = @import("engine");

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
    /// Optional per-tick root-motion world displacement delta; cleared after consumption.
    root_motion_delta: [3]f32 = .{ 0, 0, 0 },
    /// Authority/priority channel (e.g. 0 = player, 1 = AI, 2 = cutscene).
    authority: u8 = 0,
};

/// Component attaching a character controller instance to an entity.
pub const CharacterController = struct {
    /// Movement and shape tuning parameters.
    profile: CharacterProfile = .{},
    /// Opaque runtime handle assigned by `CharacterService` when created on the backend.
    runtime_handle: ?u64 = null,
    /// Whether this controller is actively simulated.
    active: bool = true,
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
        if (!state.grounded) {
            return if (state.velocity[1] > 0.1) .jumping else .falling;
        }
        if (state.stance == .crouching) {
            return .crouching;
        }
        if (state.speed < 0.05) {
            return .idle;
        }
        // Threshold between default walk (4.0) and run (7.0).
        if (state.speed > 4.5) {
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
