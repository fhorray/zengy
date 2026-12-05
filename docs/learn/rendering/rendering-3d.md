# 3D rendering

Render meshes using the integrated desktop SDK.

A 3D scene needs an active camera, a mesh uploaded to the active device, and entity transform/mesh data. `render_3d.Transform3D` and `MeshRef` are the renderer's public components. A mesh reference is not geometry creation: its ID must resolve to an uploaded mesh. The repository visual 3D example shows the upload path using the internal `gpu_3d` module; that module is not a separately public SDK import. Check the public facade before adapting low-level example code to an external game. The PBR path adds material and lighting data.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/renderer/render_3d/render_3d.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/render_3d/render_3d.zig)
- [examples/visual-3d/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/visual-3d/main.zig)
