# Lighting

Illuminate a scene with supported light types.

`pbr.DirectionalLight` uses illuminance in lux and a direction; `PointLight` and `SpotLight` use lumens, range and radius; `RectLight` defines width/height and emission settings. `AmbientLight` provides a separate ambient contribution.

```zig
const pbr = zengy.renderer.render_3d.pbr;
const sun = try app.world.spawn();
try app.world.set(sun, pbr.DirectionalLight, .{ .illuminance_lux = 10000, .shadows_enabled = true });
```
Add the transform needed by your selected light type and follow the PBR example. Use render layer masks to restrict relevant lights. Distinguish light types declared in data from features of the active rendering path.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/renderer/render_3d/pbr.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/render_3d/pbr.zig)
- [examples/visual-pbr/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/visual-pbr/main.zig)
