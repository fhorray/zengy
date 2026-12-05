# Cameras

Choose how the player sees the world.

A camera entity uses `Camera`, `CameraPose` and `Projection` from `zengy.renderer.camera`. Orthographic projection is useful for top-down or 2D games; perspective gives depth-dependent size.

```zig
const camera = zengy.renderer.camera;
const view = try app.world.spawn();
try app.world.set(view, camera.Camera, .{});
try app.world.set(view, camera.Projection, .{ .orthographic = .{ .scale = 1.0 } });
try app.world.set(view, camera.CameraPose, camera.CameraPose.lookAt(.{ 6, 8, 6 }, .{ 0, 0, 0 }, .{ 0, 1, 0 }));
```
Change the pose to follow a character; smoothing and collision avoidance are application logic. `worldToViewport` and `viewportToWorld` may return null. The built-in `FreeCamera` is a development camera, not a complete player rig.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/renderer/camera/camera.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/camera/camera.zig)
- [examples/visual-camera/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/visual-camera/main.zig)
