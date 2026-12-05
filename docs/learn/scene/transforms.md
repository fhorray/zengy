# Transforms

Position and orient objects in your world.

```zig
const Transform = zengy.scene.graph.incremental.LocalTransform3D;
try app.world.set(entity, Transform, .{ .translation = .{ 0, 2, 0 } });
```
Local transforms are relative to parents; global transforms are derived. 3D rotation is a quaternion `(x,y,z,w)`. The renderer also exposes a legacy `render_3d.Transform3D` using Euler rotation; do not assume every consumer uses it interchangeably with scene local transforms. Physics uses local scene transforms; presentation interpolation is separate from simulation.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/scene/incremental.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/incremental.zig)
- [src/renderer/render_3d/render_3d.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/render_3d/render_3d.zig)
