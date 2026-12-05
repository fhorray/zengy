# API reference

Curated reference to public SDK entrypoints and key operations. This is not an automatically generated exhaustive signature listing; the pinned source links are authoritative for overloads, full structs and error sets. SDK examples assume an initialized application unless stated otherwise.

## Contents

- [SDK and profiles](sdk.md) — `@import("zengy")`
- [Application](app.md) — `zengy.App`, `zengy.AppConfig`
- [World and entities](world.md) — `zengy.World`, `zengy.EntityHandle`
- [Components](components.md) — `zengy.core.world`
- [Queries](queries.md) — `World.query(spec)`, `SystemContext.query(spec)`
- [Scheduler](scheduler.md) — `zengy.core.scheduler`
- [Deferred commands](commands.md) — `zengy.core.CommandBuffer`
- [Resources](resources.md) — `zengy.core.ResourceRegistry`
- [Event bus](events.md) — `zengy.core.EventBus`, `EventEnvelope`
- [Observers and messages](observers.md) — `zengy.core.ObserverRegistry`, `MessageQueue(T)`
- [Relationships](relationships.md) — `zengy.core.RelationshipSet(Relation)`
- [Reflection and schemas](reflection.md) — `zengy.core.TypeRegistry`, `ReflectValue`
- [Async tasks](tasks.md) — `zengy.tasks`, `zengy.TaskPool`
- [Time and clocks](time.md) — `zengy.core.time`
- [States](states.md) — Internal state module (bootstrap registered)
- [Spatial queries](spatial.md) — `zengy.spatial`
- [Curves](curves.md) — `zengy.curves`
- [Animation](animation.md) — `zengy.animation`
- [Asset service](assets.md) — `zengy.assets.AssetService`
- [Scene and transforms](scene.md) — `zengy.scene.graph`
- [Prefabs and streaming](prefabs.md) — `zengy.scene.prefab`
- [Physics API](physics.md) — `zengy.physics`
- [Renderer](renderer.md) — `zengy.renderer`
- [Cameras](cameras.md) — `zengy.renderer.camera`
- [Input](input.md) — `zengy.platform.input`, `platform.window`, `platform.haptics`
- [Audio](audio.md) — `zengy.audio.core` (desktop), `zengy.audio` (headless)
- [UI](ui.md) — `zengy.ui.core`, `widgets`, `plume`, `markup`
- [Scripting host](scripting.md) — `zengy.scripting.host`
- [Serialization](serialization.md) — `zengy.serialization.json`, `toml`
- [Testing](testing.md) — `zengy.testing`, `zengy_testing`
- [Plugin registration](plugins.md) — `zengy.App`
- [Services](services.md) — `zengy.core.ServiceRegistry`
- [Diagnostics](diagnostics.md) — `zengy.core.Diagnostics`, `zengy.diagnostics`
- [Remote inspection](remote.md) — `zengy.remote`
