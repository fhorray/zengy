# API reference

Curated reference to public SDK entrypoints and key operations. For exhaustive signatures and type definitions matching your exact checkout, generate the native Zig Autodoc and machine-readable AI index directly from the build system:

```sh
# Native HTML Autodoc (serve via HTTP for local preview)
zig build docs -Dzengy-profile=headless
zig build docs -Dzengy-profile=desktop

# Deterministic AI JSON + Domain Markdown + Validation
zig build api-export
zig build docs-check -Dzengy-profile=headless
```

Outputs are written to `zig-out/docs/api/{headless,desktop}/index.html`, `zig-out/docs/api/packages/character/index.html`, `zig-out/docs/api-index.json`, `zig-out/docs/llms.txt`, and `zig-out/docs/ai/*.md`. SDK examples assume an initialized application unless stated otherwise.

## Contents

- [Navigation](navigation.md) — zengy.navigation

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
- [Save-game persistence](persistence.md) — `zengy.serialization.persistence`
- [Testing](testing.md) — `zengy.testing`, `zengy_testing`
- [Plugin registration](plugins.md) — `zengy.App`
- [Services](services.md) — `zengy.core.ServiceRegistry`
- [Diagnostics](diagnostics.md) — `zengy.core.Diagnostics`, `zengy.diagnostics`
- [Remote inspection](remote.md) — `zengy.remote`
