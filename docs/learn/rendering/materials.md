# Materials

Control how a surface responds to light.

```zig
const pbr = zengy.renderer.render_3d.pbr;
const material = pbr.StandardMaterial{
    .base_color = .{ 0.35, 0.65, 0.25, 1.0 },
    .metallic = 0.0,
    .roughness = 0.8,
};
```
Register the material through `MaterialRegistry.add`, then attach its handle to the mesh. Metallic and roughness are normalized values; emissive and normal/metallic-roughness/AO texture fields are separate. Alpha mode, cutoff, double-sided and unlit flags affect appearance. Use `update` rather than mutating retired handles. A custom material graph is not an existing user-facing editor.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/renderer/render_3d/pbr.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/render_3d/pbr.zig)
- [examples/visual-pbr/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/visual-pbr/main.zig)
