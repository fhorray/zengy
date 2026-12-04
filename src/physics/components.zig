//! Declarative ECS components for the physics domain.
//!
//! Entities participate in physics by combining `scene.incremental.LocalTransform3D` with
//! `RigidBody`, `Collider`, and optional modifiers (`Velocity`, `GravityScale`,
//! `MassProperties`, `PhysicsMaterial`, `CollisionLayers`, `Sensor`, etc.).

const engine = @import("engine");

/// Simulation integration mode for an entity's rigid body.
pub const RigidBodyType = enum {
    dynamic,
    static,
    kinematic,
};

/// Control authority for kinematic rigid bodies.
pub const KinematicMode = enum {
    /// Drives motion from `LocalTransform3D` via `set_kinematic_target` (or `set_pose`).
    position_based,
    /// Drives motion from `Velocity` without overwriting velocity from transform targets.
    velocity_based,
};

/// Rigid body dynamics configuration attached to an entity.
pub const RigidBody = struct {
    body_type: RigidBodyType = .dynamic,
    kinematic_mode: KinematicMode = .position_based,
    linear_damping: f32 = 0.0,
    angular_damping: f32 = 0.05,
    can_sleep: bool = true,
    start_asleep: bool = false,
    /// Convenience rotation lock preserved for simple body setups; prefer `LockedAxes` for per-axis control.
    lock_rotation: bool = false,
};

/// Primitive collision geometry attached to a `Collider`.
pub const ColliderShape = union(enum) {
    box: struct {
        half_x: f32,
        half_y: f32,
        half_z: f32 = 0.5,
    },
    sphere: struct {
        radius: f32,
    },
    capsule: struct {
        radius: f32,
        half_height: f32,
    },
};

/// Collision shape and optional local offset relative to the owning body.
pub const Collider = struct {
    shape: ColliderShape,
    local_translation: [3]f32 = .{ 0, 0, 0 },
    local_rotation: [4]f32 = .{ 0, 0, 0, 1 },
};

/// Attaches a child entity's `Collider` (plus material/layers/sensor) to another entity's `RigidBody`.
/// Enables multi-collider compositions (e.g., player body + head hitbox + ground sensor).
pub const ColliderOf = struct {
    body_entity: engine.EntityHandle,
};

/// Linear (m/s) and angular (rad/s) velocity vector synchronized with the active backend.
pub const Velocity = struct {
    linear: [3]f32 = .{ 0, 0, 0 },
    angular: [3]f32 = .{ 0, 0, 0 },
};

/// Continuous force and torque accumulator applied during `physics.sync_in`.
/// Cleared after submission unless `persistent` is true.
pub const ExternalForce = struct {
    force: [3]f32 = .{ 0, 0, 0 },
    torque: [3]f32 = .{ 0, 0, 0 },
    persistent: bool = false,
};

/// Instantaneous linear and angular impulse applied during `physics.sync_in` and cleared after application.
pub const ExternalImpulse = struct {
    impulse: [3]f32 = .{ 0, 0, 0 },
    angular_impulse: [3]f32 = .{ 0, 0, 0 },
};

/// Per-entity gravity multiplier (default `1.0`).
pub const GravityScale = struct {
    scale: f32 = 1.0,
};

/// Explicit mass and local center-of-mass override for a rigid body.
pub const MassProperties = struct {
    mass: f32 = 1.0,
    center_of_mass: [3]f32 = .{ 0, 0, 0 },
};

/// Surface friction and restitution coefficients for a collider or body.
pub const PhysicsMaterial = struct {
    friction: f32 = 0.5,
    restitution: f32 = 0.0,
};

/// Bitmask collision group memberships and interaction filter mask.
pub const CollisionLayers = struct {
    memberships: u32 = 0xFFFF_FFFF,
    filters: u32 = 0xFFFF_FFFF,

    /// Returns true when two collision layer descriptors can interact symmetrically.
    pub fn interacts(a: CollisionLayers, b: CollisionLayers) bool {
        return (a.memberships & b.filters) != 0 and (b.memberships & a.filters) != 0;
    }
};

/// Marks a collider/body as a non-solid trigger volume that emits sensor events without impulse response.
pub const Sensor = struct {
    enabled: bool = true,
};

/// Per-axis translation and rotation constraints for dynamic bodies.
pub const LockedAxes = struct {
    lock_translation_x: bool = false,
    lock_translation_y: bool = false,
    lock_translation_z: bool = false,
    lock_rotation_x: bool = false,
    lock_rotation_y: bool = false,
    lock_rotation_z: bool = false,
};

/// Sleep state synchronized from/to the backend.
pub const Sleeping = struct {
    sleeping: bool = false,
};

/// Enables Continuous Collision Detection (swept motion) for fast-moving dynamic bodies.
pub const Ccd = struct {
    enabled: bool = true,
};

/// Stores previous, current, and visually interpolated poses without overwriting `LocalTransform3D`.
pub const PhysicsInterpolation = struct {
    enabled: bool = true,
    initialized: bool = false,
    previous_pos: [3]f32 = .{ 0, 0, 0 },
    previous_rot: [4]f32 = .{ 0, 0, 0, 1 },
    current_pos: [3]f32 = .{ 0, 0, 0 },
    current_rot: [4]f32 = .{ 0, 0, 0, 1 },
    /// Derived presentation pose updated during `.update` for render consumers.
    interpolated_pos: [3]f32 = .{ 0, 0, 0 },
    interpolated_rot: [4]f32 = .{ 0, 0, 0, 1 },
};

/// Opts an entity into collision/sensor event emission when detailed filtering is enabled.
pub const CollisionEventsEnabled = struct {
    enabled: bool = true,
};

/// Opaque backend body handle stored on entities managed by a physics backend.
pub const PhysicsBodyHandle = struct {
    id: u64 = 0,
    /// Backend generation the id belongs to; ids from a replaced backend are discarded and recreated.
    epoch: u32 = 0,
    /// Per-handle slot generation to reject stale handle reuse after destruction.
    generation: u32 = 0,

    /// Marker id stored after a failed `createBody` so the sync system does not retry every step.
    /// Remove the component to request another attempt.
    pub const failed_id: u64 = ~@as(u64, 0);
};

/// Opaque backend collider handle stored on entities that attach a `Collider`.
pub const PhysicsColliderHandle = struct {
    id: u64 = 0,
    /// Backend generation the id belongs to.
    epoch: u32 = 0,
    /// Per-handle slot generation to reject stale handle reuse after destruction.
    generation: u32 = 0,
};
