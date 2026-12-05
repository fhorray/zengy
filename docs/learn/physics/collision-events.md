# Collision events

React to contacts without polling every entity pair.

The core defines collision start/end, sensor entry/exit, contact force and sleep/wake event types. `CollisionEventsEnabled` can opt in where supported. `PhysicsService.tickEvents()` exposes non-destructive per-tick storage; consume it at the appropriate fixed-update stage. The bus also publishes named events such as `physics.collision_started` in the reference example. Official Jolt/Rapier currently do not advertise collision events; a contract test is not a production event source.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/physics/collision/events.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/collision/events.zig)
- [src/physics/systems/sync.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/systems/sync.zig)
- [examples/physics/free_fall.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/physics/free_fall.zig)
