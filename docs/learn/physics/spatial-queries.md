# Spatial queries

Find physical objects along a ray or in a volume.

```zig
const physics = zengy.physics;
const service = app.resources.get(physics.PhysicsService) orelse return error.MissingPhysicsService;
if (try service.raycast(.{ .origin = .{ 0, 5, 0 }, .direction = .{ 0, -1, 0 }, .max_distance = 10 })) |hit| {
    _ = hit.entity;
}
```
A null hit is different from `MissingPhysicsBackend` or `UnsupportedPhysicsCapability`. `raycastAll` and `overlapSphere` use caller buffers and report truncation; current Jolt/Rapier do not implement these callbacks. Shape cast descriptors exist but the public service/vtable has no shape cast operation. Use reference-backend scenes for the contract and do not advertise them as Jolt functionality.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/physics/queries/queries.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/queries/queries.zig)
- [src/physics/world/physics_world.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/world/physics_world.zig)
- [examples/physics/spatial_queries.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/physics/spatial_queries.zig)
