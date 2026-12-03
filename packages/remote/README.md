# `official.remote` (`packages/remote`)

JSON-RPC 2.0 developer protocol for headless ECS inspection, schema discovery, scheduler diagnostics, simulation controls, profiler telemetry, and application-provided panels (`engine.remote/1`).

## Supported Methods

- `zengy/list_entities`: Lists up to 10,000 alive entities and attached reflected component schemas.
- `world.query`: Lists entities, optionally filtered by reflected `schema` and bounded by `limit` (default and maximum 10,000).
- `zengy/get_entity`: Inspects all reflected fields of an entity (`index`, `generation`).
- `zengy/set_component_field`: Mutates a component field live (written directly, or routed through an attached application-provided `RemoteIntegration`).
- `zengy/get_profiler`: Returns per-pass timings (`Shadow`, `SSAO`, `Forward+`, `Volumetric`, `Bloom`, `PostFX`), total frame time, and FPS from `FrameProfilerService`.
- `zengy/list_panels`: Lists panels published by an attached `RemoteIntegration`; `{"panels":[]}` when none is attached.
- `zengy/get_focus`: Returns `focused` and `hovered` entities from `InputFocus`.
- `zengy/get_logs`: Returns buffered log records from `LogService` (or `App.diagnostics`).
- `schema.list` / `schema.describe`: Enumerates reflected schemas or describes the fields and field types of one schema.
- `world.spawn` / `world.despawn`: Creates or removes an entity without attaching component payloads.
- `world.insert_component` / `world.remove_component`: Inserts a zero initialized reflected component or removes it from an entity.
- `scheduler.list_systems`: Lists registered systems by stage with enabled state.
- `scheduler.get_dependencies`: Reports a system's explicit `before` and `after` ordering constraints.
- `scheduler.enable_system` / `scheduler.disable_system`: Changes a system's enabled state.
- `diagnostics.get_metrics`: Returns entity/system counts, request count, and mutation mode.
- `simulation.pause` / `simulation.resume` / `simulation.step`: Forwards simulation control to an application callback.

## Safety and host integration

`RemoteInspectorService` is read-only by default. A host must call `setReadOnly(false)` before direct field, entity, or scheduler mutations are accepted. A validated `edit_field` integration can own field edits while read-only mode remains enabled. The service is a protocol handler, not a network listener; hosts must authenticate and bound any transport they add. Requests are capped at 1 MiB by default (`max_request_bytes`).

`handleRequest` executes synchronously on its caller's thread. Hosts must dispatch calls that can mutate state to the engine owner thread at a scheduler safe point; the service does not make arbitrary cross-thread ECS access safe. Simulation pause/resume/step are not implemented by the engine loop itself: they are forwarded to an optional `simulation_control` integration so the host can coordinate its loop correctly. The default response is an error when no such callback is configured.

## Optional application integration

`RemoteInspectorService.setIntegration(.{ .context, .edit_field, .visit_panels, .simulation_control })` lets an application take over validated field edits (called exactly once; an error is returned and never retried as a direct write), publish panels through a synchronous `PanelVisitor`, and implement simulation controls. Callbacks run only for explicit RPC requests. `clearIntegration()` restores the default behavior. An application can implement an adapter when its editing workflow needs validated edits or custom panels.
