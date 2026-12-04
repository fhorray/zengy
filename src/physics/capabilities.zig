//! Capability negotiation and explicit error taxonomy for physics backends.

/// Bitset describing optional and core features supported by an active physics backend.
pub const BackendCapabilities = packed struct(u64) {
    /// Rigid body creation, simulation stepping, and pose synchronization.
    rigid_bodies: bool = false,
    /// Trigger / sensor colliders that report overlap events without physical impulse response.
    sensors: bool = false,
    /// Automatic body sleep / wake state tracking.
    sleeping: bool = false,
    /// Continuous collision detection (swept motion).
    ccd: bool = false,
    /// Single-hit and multi-hit world-space raycasts.
    raycast: bool = false,
    /// Swept primitive casts (`shapeCast` / `shapeCastAll`).
    shapecast: bool = false,
    /// Volumetric overlap queries (`overlapSphere` / `overlapBox`).
    overlap: bool = false,
    /// Buffered contact started/ended and sensor entered/exited events.
    collision_events: bool = false,
    /// Solver-level contact filtering and modification hooks.
    contact_hooks: bool = false,
    /// Mechanical joints / constraints between bodies.
    joints: bool = false,
    /// Kinematic or virtual character controller support.
    character_controller: bool = false,
    /// Wheeled vehicle simulation support.
    vehicles: bool = false,
    /// Deformable / soft-body simulation support.
    soft_bodies: bool = false,
    /// Reserved bits for future non-breaking capability additions.
    reserved: u51 = 0,
};

/// Explicit errors returned by `PhysicsService` and backend operations.
/// Never conflate an unsupported feature or missing backend with a query miss (`null`).
pub const PhysicsError = error{
    /// No Zig or C-ABI backend is currently attached to `PhysicsService`.
    MissingPhysicsBackend,
    /// The active backend does not advertise the requested capability flag or operation.
    UnsupportedPhysicsCapability,
    /// The supplied body handle is zero, invalid, or belongs to a previous backend epoch.
    InvalidBodyHandle,
    /// The supplied collider handle is zero, invalid, or belongs to a previous backend epoch.
    InvalidColliderHandle,
    /// An exclusive backend is already registered; unregister or explicitly replace it first.
    BackendAlreadyRegistered,
    /// Attempted to unregister or replace a backend using a mismatched `owner_id`.
    InvalidBackendOwner,
    /// A C-ABI or Zig backend did not supply all mandatory vtable operations.
    IncompleteBackendVTable,
    /// Attempted to create a duplicate body on an entity that already owns one.
    BodyAlreadyExists,
    /// Attempted to create a duplicate primary collider on an entity that already owns one.
    ColliderAlreadyExists,
    /// Descriptor values failed sanity validation (NaN, Inf, negative radius/mass, zero direction, etc.).
    InvalidDescriptor,
    /// Supplied contact hook handle was not found.
    HookNotFound,
    /// Caller-supplied output slice was smaller than the number of available results.
    BufferTooSmall,
    /// The underlying backend returned an internal failure.
    BackendFailed,
};
