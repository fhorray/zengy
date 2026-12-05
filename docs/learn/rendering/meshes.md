# Meshes

Represent geometry with vertices and indices.

The `render_3d.gltf` module includes a glTF loader and primitive mesh helpers. Use valid buffers and vertex formats; keep CPU data alive until upload is complete. `MeshRef` contains material reference and bounds used during extraction and culling. Use glTF JSON with supported embedded/external buffers as demonstrated by the loader; do not assume every glTF extension, skeletal animation, GLB or arbitrary importer is supported. GPU upload and destruction need the correct device context.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/renderer/render_3d/gltf.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/render_3d/gltf.zig)
- [src/renderer/render_3d/gpu/gpu_3d.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/render_3d/gpu/gpu_3d.zig)
