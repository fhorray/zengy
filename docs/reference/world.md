# World and entities

**Namespace:** `zengy.World`, `zengy.EntityHandle`, `zengy.VisibilityGate`

`spawn() !EntityHandle`, `despawn(entity) !bool`, `isAlive(entity) bool`, `isVisible(entity) bool`, `getGuid(entity) ?EntityGuid`, `guidHighWatermark() EntityGuid`, `restoreGuids(records,next_guid_floor) !void`, `pendingEntityReference(owner_guid,type_id,field_offset) ?EntityGuid`, `resolvePendingEntityReferences() !usize`, `set(entity,T,value) !void`, `get(entity,T) ?*T`, `getConst(entity,T) ?*const T`, `has(entity,T) bool`, `remove(entity,T) !bool`, `spawnBundle(bundle)`, `setBundle(entity,bundle)`, and `spawnBatch(Bundle,values)` are the main entity and component operations. Entity handles are runtime-local and generational; GUIDs are the cross-world save identity. Respect structural borrows and allocator ownership for returned data.

`spawnGated(&gate)` creates an alive but query-hidden entity. `VisibilityGate.setActive` changes the shared gate state; do this at a scheduler boundary, and keep the gate alive until every gated entity is despawned or detached. ECS queries and default reflected world snapshots skip hidden entities. `isAlive` remains true for hidden handles, while `isVisible` reports whether they can participate in queries. Direct component access through a handle still works for setup and teardown code.

`resolvePendingEntityReferencesForGate(&gate)` resolves references among visible entities and entities owned by that closed gate before a streamed region is exposed. `WorldSerializeOptions.include_hidden_entities` defaults to `false`; set it only when explicitly serializing selected staged handles. World snapshot references store GUIDs, and links to absent regions remain pending until owner and target are resident. `restoreGuids` rejects zero or duplicate IDs and invalid handles, and can preserve IDs consumed by entities outside a filtered snapshot.

## See also

- [Prefab and regional streaming reference](prefabs.md)
- [World streaming guide](../learn/scene/world-streaming.md)
- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/world.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/world.zig)
- [src/core/reflection.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/reflection.zig)
