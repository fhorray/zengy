//! Public facade for the `official.character` package.
//!
//! Provides backend-neutral 3D character controller components, deterministic movement
//! math, grounding/platform compensation, `CharacterService` with `CharacterBackendVTable`,
//! `MockCharacterBackend`, `JoltCharacterAdapter`, and fixed-update ECS systems.

/// ECS components, enums, and events for character controllers.
pub const components = @import("components.zig");
/// Pure deterministic movement math.
pub const movement = @import("movement.zig");
/// Edge-triggered grounding transitions and moving-platform velocity compensation.
pub const grounding = @import("grounding.zig");
/// Backend vtable, `MockCharacterBackend`, and `CharacterService`.
pub const controller_service = @import("controller_service.zig");
/// Fixed-update and presentation systems plus ordering set constants.
pub const systems = @import("systems.zig");
/// Engine module registration (`module()`).
pub const plugin = @import("plugin.zig");
/// Backend adapters (e.g. Jolt `CharacterVirtual`).
pub const backends = struct {
    pub const jolt = @import("backends/jolt.zig");
};

// Re-export core public types at the package root.
pub const CharacterProfile = components.CharacterProfile;
pub const CharacterStance = components.CharacterStance;
pub const GroundState = components.GroundState;
pub const RootMotionMode = components.RootMotionMode;
pub const FacingMode = components.FacingMode;
pub const MovementAuthority = components.MovementAuthority;
pub const arbitrateIntent = components.arbitrateIntent;
pub const MovementIntent = components.MovementIntent;
pub const CharacterController = components.CharacterController;
pub const CharacterMovementState = components.CharacterMovementState;
pub const LocomotionState = components.LocomotionState;
pub const CharacterEventKind = components.CharacterEventKind;
pub const CharacterEvent = components.CharacterEvent;
pub const CharacterTeleportRequest = components.CharacterTeleportRequest;

pub const CharacterCreateDesc = controller_service.CharacterCreateDesc;
pub const CharacterShapeDesc = controller_service.CharacterShapeDesc;
pub const CharacterBackendVTable = controller_service.CharacterBackendVTable;
pub const PoseHistory = controller_service.PoseHistory;
pub const ProfileSnapshot = controller_service.ProfileSnapshot;
pub const MockCharacterBackend = controller_service.MockCharacterBackend;
pub const CharacterService = controller_service.CharacterService;
pub const JoltCharacterAdapter = backends.jolt.JoltCharacterAdapter;

pub const SetIntent = systems.SetIntent;
pub const SetSimulate = systems.SetSimulate;
pub const SetSync = systems.SetSync;
pub const SetInterpolate = systems.SetInterpolate;
pub const syncAnimatorRootMotionSystem = systems.syncAnimatorRootMotionSystem;

/// Returns the `engine.Module` for registering `official.character` with an `engine.App`.
pub const module = plugin.module;
