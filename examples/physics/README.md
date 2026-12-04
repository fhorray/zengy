# Physics Examples

Headless verification scenes demonstrating `zengy`'s agnostic Physics Core (`src/physics/`).

## Layout

- `helpers/reference_backend.zig` — Self-contained Zig reference implementation of `physics.PhysicsBackendVTable` using only public `engine` and `physics` contracts.
- `free_fall.zig` — Free-fall, ground collision, per-entity `GravityScale`, and `physics.collision_started` events.
- `explosion_plugin.zig` — Independent `ExplosionPlugin` scheduled between `physics.SetSyncIn` and `physics.SetStep` using `overlapSphere` and `applyEntityImpulse`.
- `spatial_queries.zig` — `raycast`, `raycastAll` (including buffer truncation reporting), `CollisionLayers`, and `QueryFilter.exclude_entity`.
- `main.zig` — Unified headless runner executing all scenes.
- `visual.zig` — Interactive 3D visual showcase (bouncing crates, `Space` for explosion impulse, `R` to reset, `WASD` camera).

## Commands

```sh
zig build run-physics-scenes
zig build test-physics-scenes
zig build run-visual-physics -Dzengy-profile=desktop
```
