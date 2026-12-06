# Prefabs and regional streaming

**Namespace:** `zengy.scene.prefab`

`PrefabLibrary`, `Prefab`, `Prepared`, `InstantiateOptions`, and `Instance` provide prepare, commit, reinstantiate, merge, and diff operations. JSON and cooked prefab formats require valid schemas. Prefabs declare and validate `asset_dependencies`; `prepare` requires the application resolver to confirm every declared URI before producing a plan. The cooked binary format is version 2 and includes those dependencies. `prefab.prepare` produces an owned plan without mutating a `World`; `prefab.commit` applies one directly when atomic, unbudgeted creation is appropriate.

## Region lifecycle

`CellStreamer` owns stable `RegionId` definitions and the runtime state for each region. A definition contains a scene or prefab URI, optional finite bounds, portal graph, spawn anchors, dependencies, asset and navigation URIs, load priority, and a simulation policy. Define every region before requesting any region, because portal and dependency references are validated against the complete definition set. Dependencies are not requested automatically; the game requests them and a dependent region remains ready until they are active.

The lifecycle is `unloaded -> preparing -> ready -> activating -> active -> deactivating -> unloading -> unloaded`, with `failed` and `cancelled` terminal outcomes. Request generations reject late worker results. `preparationTicket` returns caller-owned copies of the definition and saved region payload. A worker can use those inputs to prepare content; the owner thread then transfers its `Prepared` plan to `publishPrepared`. That call consumes the plan whether it accepts or discards it. Preparation itself is supplied by the game because the streamer does not own the prefab library or worker pool.

Cancellation invalidates the generation immediately. If a worker has a ticket, acknowledge its completion with `completePreparation` or publish its stale result before requesting that region again; the retained asset references stay pinned until then. A stale result is discarded without disturbing a newer request. `failPreparation` reports a worker error and releases the region's retained assets.

Call `update(world, io, budget)` at the scheduler's structural-mutation boundary. The entity, operation, and monotonic-time limits bound each update; set `max_work_ns` to zero to disable only the time limit. Regions are ordered by lifecycle urgency and authored priority, then receive work in short rounds so a large region does not monopolize all operations. `max_staged_entities` covers the retained prepared plan, its hidden entity copies during activation, and reservations for accepted work. `max_owned_entities` covers resident entities and ownership reservations. When capacity is unavailable, work waits or a plan that cannot fit the shared staging limit fails with `RegionExceedsCapacity`.

Use `resourceCounts()` to inspect resident ownership, hidden staging, and both reservations when tuning those limits. The counters measure entity slots, not bytes inside game components or external resources.

Activation incrementally creates entities behind a `World.VisibilityGate`, applies components and hierarchy links, resolves pending persistent references, and runs the activation callback before opening the gate. ECS queries and default world snapshots cannot see staged entities. An activation failure closes the gate and rolls back staged entities within later update budgets. `beginUnload` closes the gate, deactivates participants, captures game state, and removes entities in bounded batches. A dependent region must settle before its dependency can unload. A hook or despawn error leaves the lifecycle state available for retry and records the last error in `progress`.

## Integrating game services

Install `LifecycleHooks` before defining regions. Acquisition and release callbacks retain asset and navigation resources; `acquire_fn` must undo any partial acquisition itself if it returns an error. `dependencies_ready_fn` gates activation on those resources. `activate_fn` and `deactivate_fn` connect physics bodies, navigation tiles, animation and character runtimes, audio sources, UI prompts, or other game-owned participants. If activation fails after partial work, the streamer calls `deactivate_fn` during rollback; without that hook, `activate_fn` must be transactional. Deactivation and state capture must tolerate retries after partial failure. `capture_state_fn` must persist changes before unload; if saving fails, the region stays resident and the callback is retried. Return a new allocator-owned payload to replace the retained region state, or `null` to keep the previous payload.

`setRegionState` replaces opaque game-owned bytes and a schema version. `restoreRegionState` and `exportRegionStates` also preserve the last abstract-simulation game time. Exported snapshots are owned by the caller and ordered by ascending region ID. A preparation ticket copies the retained payload and timestamp for the worker. The game can store those snapshots in `persistence.RegionStore`; serialization of farm rules, schedules, or other gameplay data remains game-owned.

`transferEntity` moves an entity between active regions without respawning it or changing its persistent GUID. `detachPersistentEntity` removes region ownership and visibility gating so a player or global entity survives region teardown. The game remains responsible for any separate player/NPC persistence records and integration callbacks associated with a transfer.

`requestPortalDestination` starts destination preparation or returns the existing token while that destination is preparing, ready, activating, or active; a deactivating destination reports `RegionUnloading`. `portalReady` becomes true only after both ends are active. Bounds, anchor selection, hysteresis, loading overlays, and world-coordinate policy belong to the game. `advanceGameTime` advances reduced or abstract simulation in deterministic region-ID order using game milliseconds, independent of wall-clock time and pause state. Reduced simulation ticks active regions at its configured interval. Abstract simulation also receives elapsed time for unloaded regions, so its callback can update the retained game payload without loading thousands of entities. Non-full tiers require a simulation hook; the engine does not implement farming or other game rules.

For shutdown, call `beginShutdown`, continue `update`, and cancel or acknowledge outstanding worker preparations until `isShutdownComplete` returns true. Then `deinit` releases definitions and saved-state buffers. The world must outlive all region gates and teardown.

## See also

- [World streaming guide](../learn/scene/world-streaming.md)
- [World and entities](world.md)
- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/scene/prefab/prefab.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/prefab/prefab.zig)
- [src/scene/prefab/streaming.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/prefab/streaming.zig)
