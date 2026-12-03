# Data Infrastructure

Headless data features added in Phase 3 of core evolution.

## Typed and asynchronous assets

`AssetService.loadTypedFromBytes(T, uri, source, decode, destroy)` stores one decoded value per raw asset handle. The service calls `decode` on initial load and before a reload swap. If decoding fails during reload, the existing asset remains active. Retired byte and typed payloads remain valid until `collectGarbage()`.

`AssetService.requestImport(task_pool, uri, source)` copies the request inputs and schedules importer work as I/O. Poll `AssetRequest.state()`, then call `complete()` on the host thread to publish into the cache. Call `deinit()` to cancel/join unfinished work and release request storage. Worker importers must treat inputs as immutable and return allocations from the supplied allocator.

## Reflection values and filtered snapshots

`ReflectValue` represents nulls, booleans, numbers, strings, arrays, objects, optional values, and tagged values. It supports deep cloning, `getPath`, `setPath` for existing properties, equality, and changed-property path diffs. Property paths use dots and numeric array indexes, for example `stats.weapons.0.damage`.

`TypeRegistry.serializeWorldFiltered` takes optional entity and stable-type selections. A null entity/type selection includes all; an empty selection includes none. Selected entity order is retained, while duplicate or stale handles are rejected.

## Prefab diff, merge, and streaming

`Prefab.diff` reports entity-level additions, removals, and modifications. `Prefab.mergeThreeWay(base, local, remote)` incorporates non-conflicting remote changes, preserves local edits and deletions when both sides conflict, and adds remote-only entities. Component blobs are merged at entity granularity; field-level prefab conflict resolution is a future extension.

`CellStreamer.requestPriority` accepts a caller-defined integer priority. Higher priorities commit first; equal priorities remain FIFO. Applications can derive priority from player position, urgency, or gameplay policy. Spatial cell selection remains caller-owned so the streaming package does not assume a coordinate system.
