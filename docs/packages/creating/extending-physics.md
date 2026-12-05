# Extending physics

Build a solver-independent gameplay package.

Schedule work in `.fixed_update` after `physics.SetSyncIn.name` and before `physics.SetStep.name` when applying forces to synchronized bodies. Check `PhysicsService.hasBackend()` and capabilities, handle unsupported errors and query truncation. The `ExplosionPlugin` example uses `overlapSphere` and `applyEntityImpulse` with a reference backend; Jolt lacks overlap today. A solver author implements `PhysicsBackendVTable` (mandatory lifecycle, poses, step; optional callbacks) or the versioned native slot. Never expose native pointer handles as ECS identity. Contact hooks are supported by the Zig contract, not the physics C ABI.

## See also

- [Readme](README.md)
- [Using Packages](../using-packages.md)

## Source reference

- [src/physics/backend/interface.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/backend/interface.zig)
- [src/physics/world/physics_world.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/world/physics_world.zig)
- [examples/physics/explosion_plugin.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/physics/explosion_plugin.zig)
