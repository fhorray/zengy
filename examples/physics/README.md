# Physics Examples

Headless and visual 3D test scenes demonstrating `zengy`'s agnostic Physics Core (`src/physics/`).

## Layout

- `helpers/reference_backend.zig` — Self-contained Zig reference implementation of `physics.PhysicsBackendVTable` supporting separate colliders, gravity scaling, mass, velocities, forces, impulses, locked axes, sensors, collision events, and spatial queries (`raycast`, `raycastAll`, `overlapSphere`).
- `helpers/scene_loader.zig` — JSON scene parser and entity spawner/despawner for `scenes/*.json`.
- `scenes/` — Data-driven JSON scene definitions:
  - `01_gravity_and_bounce.json` — Per-entity `GravityScale`, `PhysicsMaterial.restitution`, and radial explosion (`overlapSphere` + `applyEntityImpulse`).
  - `02_kinematic_platform_stack.json` — Oscillating `RigidBodyType.kinematic` elevator lifting stacked dynamic boxes.
  - `03_sensors_and_events.json` — Non-blocking `Sensor` volume triggering `physics.sensor_entered` / `physics.sensor_exited`.
  - `04_force_fields_and_mass.json` — Wind + central updraft force field acting on bodies with different `MassProperties.mass`.
  - `05_spatial_queries_and_layers.json` — Sweeping `raycast` highlighting pillars filtered by `CollisionLayers`.
  - `06_locked_axes_cannon.json` — `LockedAxes` rail sliders, vertical pistons, and `ExternalImpulse` bursts.
- Headless verification suites:
  - `free_fall.zig`
  - `explosion_plugin.zig`
  - `spatial_queries.zig`
  - `kinematic_and_sensors.zig`
  - `force_fields_and_locks.zig`
  - `main.zig` (runs all 5 headless suites + validates loading/stepping/reaping of all 6 JSON scenes)
- Visual 3D Testbed:
  - `visual.zig` — Interactive 3D renderer with Plume UI dropdown, collapsible `F1` menu, `Tab` / `1-6` scene switching, `Space` scene actions, `R` reload, `WASD/QE + Shift + RMB` fly camera, and 3D debug gizmos.

## Commands

```sh
zig build run-physics-scenes
zig build test-physics-scenes
zig build run-visual-physics -Dzengy-profile=desktop
```
