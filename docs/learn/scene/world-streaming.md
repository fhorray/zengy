# World streaming

Load nearby cells and unload distant cells.

Use `CellStreamer.request` or `requestPriority` with a prepared prefab and instantiate options; call `update(world, max_entities)` with a per-frame budget. Cancel queued cells and unload loaded cells as they leave the active area. Cell selection, world coordinates, LOD, terrain meshes and persistence are game/package responsibilities. The procedural-world example demonstrates chunk generation, not a full terrain renderer.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/scene/prefab/streaming.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/prefab/streaming.zig)
- [examples/plugins/procedural-world/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/plugins/procedural-world/main.zig)
