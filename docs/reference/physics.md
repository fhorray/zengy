# Physics API

**Namespace:** `zengy.physics`

Components: `RigidBody`, `Collider`, `ColliderOf`, `Velocity`, `ExternalForce`, `ExternalImpulse`, `GravityScale`, `MassProperties`, `PhysicsMaterial`, `CollisionLayers`, `Sensor`, `LockedAxes`, `Sleeping`, `Ccd`, `PhysicsInterpolation`, `CollisionEventsEnabled` and internal managed handles. Shapes: box/sphere/capsule. `PhysicsConfig` sets gravity and capacity/substeps. `PhysicsService`: `hasBackend`, `getCapabilities`, `supportsSeparateColliders`, `bodyHandleFor`, `colliderHandleFor`, `setEntityVelocity`, `applyEntityForce`, `applyEntityImpulse`, `teleport`, `raycast`, `raycastAll`, `overlapSphere`, `tickEvents`. Handles validate generation/epoch. Optional operations may return `UnsupportedPhysicsCapability`; missing backend is distinct from a miss. No public shape cast/joint API today. The current native physics ABI is 4.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/physics/physics.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/physics.zig)
- [src/physics/components.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/components.zig)
- [src/physics/world/physics_world.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/world/physics_world.zig)
- [src/physics/backend/cabi.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/backend/cabi.zig)
