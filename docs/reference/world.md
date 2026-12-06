# World and entities

**Namespace:** `zengy.World`, `zengy.EntityHandle`

`spawn() !EntityHandle`, `despawn(entity) !bool`, `isAlive(entity) bool`, `getGuid(entity) ?EntityGuid`, `guidHighWatermark() EntityGuid`, `restoreGuids(records,next_guid_floor) !void`, `pendingEntityReference(owner_guid,type_id,field_offset) ?EntityGuid`, `resolvePendingEntityReferences() !usize`, `set(entity,T,value) !void`, `get(entity,T) ?*T`, `getConst(entity,T) ?*const T`, `has(entity,T) bool`, `remove(entity,T) !bool`, `spawnBundle(bundle)`, `setBundle(entity,bundle)`, `spawnBatch(Bundle,values)`. Entity handles are runtime-local and generational; GUIDs are the cross-world identity. World snapshot references store GUIDs, and links to absent regions remain pending until the owner and target are resident. `restoreGuids` rejects zero or duplicate IDs and invalid handles, and can preserve IDs consumed by entities outside a filtered snapshot. Respect structural borrows and allocator ownership for returned data.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/world.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/world.zig)
