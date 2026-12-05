# Prefabs and streaming

**Namespace:** `zengy.scene.prefab`

`PrefabLibrary`, `Prefab`, `Prepared`, `InstantiateOptions`, `Instance` implement prepare/commit/reinstantiate and merge/diff paths. JSON and cooked formats require valid schemas. `CellStreamer.init`, `request`, `requestPriority`, `isLoaded`, `isQueued`, `cancel`, `update(world,max_entities)`, `unload`, `deinit` control budgeted instantiation. Spatial cell selection is caller policy.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/scene/prefab/prefab.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/prefab/prefab.zig)
- [src/scene/prefab/streaming.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/prefab/streaming.zig)
