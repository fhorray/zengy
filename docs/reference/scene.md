# Scene and transforms

**Namespaces:** `zengy.scene.graph`, `zengy.scene.authoring`

Scene types include `Transform2D`, `Parent`, hierarchy links, incremental local/global 2D/3D transforms, and presentation transforms. `graph.reparent` validates cycles and supports preserving world pose; `despawnNode` selects deletion policy. `SceneSnapshot.capture` and `restore` serialize supported registered components. Do not persist backend resource pointers. See `incremental` for quaternion transforms and propagation.

`authoring` defines the `zengy.scene/1` glTF metadata convention, validated `zengy.scene-authoring/1` documents, application-supplied batch placement callbacks, stable-ID reimport diagnostics, and transform undo/redo. Placement batches own their spawned entities and roll them back if spawning or hierarchy linking fails. See the [scene authoring workflow](../learn/scene/authoring-workflow.md) for Blender conventions, the GLB import policy, and the visual gizmo example.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/scene/scene.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/scene.zig)
- [src/scene/graph.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/graph.zig)
- [src/scene/incremental.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/incremental.zig)
