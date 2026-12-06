# Scene authoring workflow

Use Blender for source meshes and node hierarchies, export a GLB, and reference it from editable scene or prefab data. The engine keeps imported source assets separate from placement overrides. Gameplay behavior stays in the game through metadata import callbacks and placement spawners.

## Blender and GLB conventions

- Set Blender to Metric and use one unit per meter. Apply mesh-space transforms before export when those transforms should belong to the geometry; keep object transforms for authored scene placement.
- Use glTF's right-handed, Y-up coordinates. The importer reads the GLB transforms as authored and does not apply project-specific scale conversion.
- Use mesh objects for renderable geometry and Blender's glTF PBR materials for base color, metallic, roughness, normal, occlusion, and emissive inputs. The typed importer currently reads mesh and material data.
- The current typed importer does not import glTF cameras or light objects. Keep game cameras and lights in game data, or author empty marker nodes and map them through the application metadata hook. Node `extras` survive import; camera/light definitions and extension payloads do not have a typed runtime representation yet.
- Author collider proxies as ordinary mesh or empty nodes with `extras.zengy.role = "collision-proxy"`. Put game-owned shape data in a namespace such as `extras.game.collider`; the engine preserves the JSON but does not create physics bodies. Keep proxy meshes out of visual geometry by filtering them in the game's import callback.
- Give every node used by game data an explicit stable ID in `extras.zengy.stable_id`. Keep it unchanged when moving or renaming the node. Do not persist Blender names, glTF node array indices, or runtime entity handles as identity.
- Keep source GLBs immutable during placement edits. Save placement transforms in a `zengy.scene-authoring/1` JSON document instead.

## Metadata convention

```json
{
  "extras": {
    "zengy": {
      "schema": "zengy.scene/1",
      "stable_id": "village.blacksmith.front_door",
      "role": "door-anchor",
      "asset_uri": "project://village/doors.glb#Door"
    },
    "game": {
      "kind": "door",
      "destination": "village.blacksmith.interior"
    }
  }
}
```

`zengy.scene/1` requires a non-empty `stable_id`. The engine recognizes optional `role` and `asset_uri`, validates the schema and URI, preserves the complete `extras` JSON, and offers the parsed metadata to `render_3d.spawnGltfScene`'s `NodeMetadataImporter`. The callback can resolve the raw game namespace and attach game-registered components. The engine never assigns meaning to `game.kind`.

Suggested role values are `spawn-anchor`, `door-anchor`, `interaction-point`, `collision-proxy`, `light-anchor`, and `camera-anchor`. These are conventions for projects; applications may define additional roles and payload fields. IDs should be unique within a scene asset. `SceneInstance.findNodeByStableId` resolves imported nodes by the authored ID, and import fails on duplicate IDs in the instantiated glTF scene.

## Editable scene documents and batch placement

`scene.authoring.SceneDocument` stores a source URI, declared dependencies, and placement records. Each placement has a stable logical ID, optional source node ID, optional parent ID, asset or prefab URI, and a local transform. `zengy.scene-authoring/1` JSON can be parsed and validated without a window or renderer. Validation checks URI syntax, duplicate IDs, missing references, parent cycles, and finite transform values; the project resolver checks whether referenced assets actually exist.

`scene.authoring.instantiateDocument` validates the document and asset references before invoking a `PlacementSpawner`. The application supplies a single spawn/parent/despawn adapter that decides whether each record becomes a prefab, imported node, or game entity. The batch spawns all records before applying parent links, so children may precede parents in the file. It rolls back created entities on failure and owns the successful entities until `PlacementBatch.deinit`. This provides batch placement without hand-written spawn code for every object while leaving game semantics extensible.

Prefab definitions also declare `asset_dependencies`. JSON loading, cloning, diff/three-way merge, prepare, and cooked prefab format version 2 preserve and validate them. Instantiation requires the application's asset resolver whenever dependencies are declared.

## Reimport and placement editing

Compare reimported nodes by stable ID with `scene.authoring.diffSourceNodes`. The report identifies additions, removals, renames, changed IDs, and deleted nodes with placement overrides. It does not rewrite the scene document; the application can present conflicts and decide how to resolve them without losing existing overrides.

`scene.authoring.TransformHistory` records placement transforms by stable placement ID and supports undo/redo. `zig build run-visual-gizmos -Dzengy-profile=desktop` demonstrates picking, translation/rotation/scale gizmos, a placement inspector, Ctrl+Z/Ctrl+Y, and Ctrl+S. Saving atomically writes `zig-out/scene-authoring/visual-gizmos.scene.json`; it never writes back to a GLB.

## Pipeline summary

1. Author geometry and explicit metadata in Blender; export GLB.
2. Load the typed scene asset and spawn it through `render_3d.spawnGltfScene`.
3. Validate stable IDs and map game metadata through `NodeMetadataImporter`.
4. Reuse objects as prefabs, declaring their asset dependencies.
5. Store region instances and transform overrides in validated scene JSON; instantiate them through one application `PlacementSpawner`.
6. Reimport source GLBs and review stable-ID diagnostics before accepting changes.

This workflow provides authoring data, engine hooks, and a minimal in-game placement example. It is not a full editor: camera/light import, automatic collider generation, automatic prefab conversion, and game-specific metadata semantics remain application work.

## See also

- [Scene graph and transforms](../../reference/scene.md)
- [Prefabs and world streaming](../../reference/prefabs.md)
- [Renderer and glTF import](../../reference/renderer.md)
- [Asset importers](asset-importers.md)
