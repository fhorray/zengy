# 2D rendering

Create sprites in a 2D world.

```zig
const scene = zengy.scene.graph;
const renderer = zengy.renderer.render_2d;
const entity = try app.world.spawn();
try app.world.set(entity, scene.Transform2D, .{ .x = 0, .y = 0 });
try app.world.set(entity, renderer.Sprite, .{ .width = 64, .height = 64 });
```
Configure an active orthographic camera. Sprite properties include width, height, RGBA color, texture ID, UV bounds and layer. `Visibility` can hide a sprite. Texture IDs must refer to valid renderer resources; a default white rectangle is a good starting point. This is Zig ECS rendering, not the script `draw_rect` queue.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/renderer/render_2d/render_2d.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/render_2d/render_2d.zig)
- [examples/visual-2d/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/visual-2d/main.zig)
