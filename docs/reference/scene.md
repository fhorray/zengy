# Scene and transforms

**Namespace:** `zengy.scene.graph`

Scene types include `Transform2D`, `Parent`, hierarchy links, incremental local/global 2D/3D transforms, and presentation transforms. `graph.reparent` validates cycles and supports preserving world pose; `despawnNode` selects deletion policy. `SceneSnapshot.capture` and `restore` serialize supported registered components. Do not persist backend resource pointers. See `incremental` for quaternion transforms and propagation.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/scene/scene.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/scene.zig)
- [src/scene/graph.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/graph.zig)
- [src/scene/incremental.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/incremental.zig)
