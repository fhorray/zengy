# `official.physics` (`src/physics`)

Agnostic, ECS-first physics core for `zengy`.

## Layout

- `physics.zig` — Public facade re-exporting all contracts, components, queries, events, and systems.
- `module.zig` — Registers components (with ECS change tracking), `PhysicsConfig`, `PhysicsService` (`engine.physics/1`), `cabi.Slot` (`engine.physics.backend/2`), and ordered systems with explicit `reads`/`writes` access declarations.
- `config.zig` — `PhysicsConfig` (gravity, capacities, substeps, worker threads, interpolation).
- `capabilities.zig` — `BackendCapabilities` bitset and explicit `PhysicsError` taxonomy.
- `validation.zig` — Central descriptor validation (`validateBodyDesc`, `validateColliderDesc`, `validateRaycastDesc`, `validateConfig`).
- `components.zig` — Declarative components (`RigidBody`, `Collider`, `ColliderOf`, `Velocity`, `ExternalForce`, `ExternalImpulse`, `GravityScale`, `MassProperties`, `PhysicsMaterial`, `CollisionLayers`, `Sensor`, `LockedAxes`, `Sleeping`, `Ccd`, `PhysicsInterpolation`, `CollisionEventsEnabled`, `PhysicsBodyHandle`, `PhysicsColliderHandle`).
- `backend/interface.zig` — `PhysicsBackendVTable`, `ContactHook`, quaternion/Euler helpers, and pose interpolation.
- `backend/cabi.zig` — Versioned C ABI v2 (`engine.physics.backend/2`) with mandatory vtable validation and host-controlled attach/detach callbacks.
- `world/physics_world.zig` — `PhysicsService` with exclusive backend ownership, generational handle validation, substep-invariant continuous forces, multi-owner contact hooks, and non-destructive per-tick event storage.
- `systems/sync.zig` — Public system sets (`physics.prepare`, `physics.sync_in`, `physics.before_step`, `physics.step`, `physics.sync_out`, `physics.events`, `physics.after_step`, `physics.interpolate`).

See [docs/roadmap/physics.md](../../../docs/roadmap/physics.md) for the multi-phase roadmap.
