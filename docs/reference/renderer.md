# Renderer

**Namespace:** `zengy.renderer`

`render_2d.Sprite` and `Visibility` support sprite extraction. `render_3d.Transform3D`, `MeshRef`, `Render3DService`, `pbr.StandardMaterial`, `MaterialRegistry`, lights and environments provide 3D data. `prism` controls view settings and extensions, `helios` optional indirect lighting. `gpu` provides device/frame contracts; `wgpu` is desktop-only. Graphics resources require a live device; use compatible frame ownership and handle lifetime. Public namespace access does not mean every internal pass can be replaced.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/zengy.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/zengy.zig)
- [src/renderer/render_3d/pbr.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/render_3d/pbr.zig)
- [src/renderer/prism/prism.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/prism/prism.zig)
