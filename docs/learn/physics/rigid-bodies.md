# Rigid bodies

Choose static, dynamic or kinematic motion.

```zig
const physics = zengy.physics;
const body = try app.world.spawn();
try app.world.set(body, physics.LocalTransform3D, .{ .translation = .{ 0, 3, 0 } });
try app.world.set(body, physics.RigidBody, .{ .body_type = .dynamic });
try app.world.set(body, physics.Collider, .{ .shape = .{ .sphere = .{ .radius = 0.5 } } });
```
Use a static box for a floor, a dynamic sphere for falling objects, and kinematic bodies for controlled movement. This snippet assumes initialized physics components and an active provider; the body is synchronized at a physics tick. `MassProperties`, `GravityScale` and `LockedAxes` are optional modifiers whose effective support is backend-dependent.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/physics/components.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/components.zig)
- [examples/physics/free_fall.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/physics/free_fall.zig)
