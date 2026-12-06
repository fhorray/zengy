# World streaming

Use `prefab.streaming.CellStreamer` to move between authored regions, villages, interiors, or other independently prepared scenes. The streamer owns lifecycle and bounded world mutation; the game owns spatial selection, content lookup, simulation rules, and persistence formats.

## Define the region graph

Assign each region a stable `RegionId` and a unique `scene_uri`. Add finite bounds when the game uses spatial selection, or define spawn anchors and directed portals for explicit transitions. Add dependencies for shared regions that must already be active. Register every definition before requesting one so portal targets, anchors, and dependency cycles can be validated.

Prioritize only the regions that the game intends to load. `load_priority` orders work within lifecycle urgency. The streamer does not choose regions from player coordinates, add hysteresis, or create terrain.

## Prepare and activate

1. Call `requestRegion(id)` to get a generation-bearing preparation token.
2. Call `preparationTicket(token)` to copy the region definition and previous opaque state into worker-owned memory.
3. On the worker, resolve the scene or prefab and call `prefab.prepare` with the game's `TypeRegistry` and prefab options. Keep any source prefab and registry alive for that work.
4. Transfer the resulting owned `Prepared` plan to the world owner thread and call `publishPrepared(token, plan, options)`. The streamer consumes the plan even when a late generation is rejected.
5. At a structural-mutation boundary, call `update(world, io, budget)` each frame. Choose entity, operation, and time limits that fit the frame budget; callbacks must also be bounded.

The plan is committed incrementally behind a visibility gate. Components, hierarchy links, and persistent entity references are fixed up before the region becomes query-visible. `progress(id)` reports activation or teardown progress, and `state(id)` reports its lifecycle state. Region work shares staging and ownership limits. A dependent region waits in `ready` until its dependencies and asset hooks report readiness.

If preparation fails, call `failPreparation(token, err)`. If it is cancelled, call `cancelRegion(id)` and let the worker acknowledge completion with `completePreparation(token)` or publish the stale result. A new request for that region waits until the old worker and its retained asset references are released.

## Connect game lifecycle and persistence

Set `LifecycleHooks` before defining regions. `acquire_fn` and `release_fn` retain region resources, `dependencies_ready_fn` waits for asset or navigation readiness, and `activate_fn` / `deactivate_fn` create and remove game-side physics, navigation, animation, audio, UI, or character participants. Make deactivation safe to retry after a partial failure.

Before unload, `capture_state_fn` stores mutable game state. If it returns an error, the region stays resident and the next `update` retries; no region entities are despawned first. Store retained opaque state with `setRegionState`, restore it before requesting a region, and export deterministic snapshots with `exportRegionStates` for a game-owned save system such as `persistence.RegionStore`.

Use `requestPortalDestination` to preload an authored destination and poll `portalReady` before moving the player across. `transferEntity` preserves an entity's GUID while changing its region owner. `detachPersistentEntity` excludes a player or global object from region teardown. Persisted IDs and any separate player/NPC state remain game-owned.

`advanceGameTime(now_ms)` drives reduced or abstract simulation while the game clock is advancing. A pause should leave this clock unchanged. Reduced simulation ticks active regions at its configured interval. Abstract simulation also runs for unloaded regions; its callback can update opaque retained state without instantiating the scene. Save snapshots preserve each region's last abstract-simulation timestamp so restored regions catch up from the saved game time exactly once. Non-full tiers require a game callback that applies elapsed-time changes deterministically.

## Drain on shutdown

Call `beginShutdown`, keep calling `update`, and complete or cancel outstanding worker jobs until `isShutdownComplete()` returns true. Only then call `deinit`. The `World` and all external lifecycle services must remain alive through teardown.

## See also

- [Prefab and regional streaming reference](../../reference/prefabs.md)
- [World and entities](../../reference/world.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/scene/prefab/streaming.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/prefab/streaming.zig)
- [examples/plugins/procedural-world/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/plugins/procedural-world/main.zig)
