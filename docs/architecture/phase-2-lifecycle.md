# Integrated Engine Phase 2: Lifecycle and Ownership

This record captures the lifecycle contracts established while simplifying internal
dependencies. The `ModuleRegistry` remains the compatibility lifecycle for official
subsystems, third-party Zig modules, and native ABI extensions. Statically known Zig
plugins can use `App.addPlugin` and are adapted to that same lifecycle.

## Lifecycle guarantees

- Module dependencies resolve deterministically from required and optional capabilities,
  independent of registration order.
- If `build` fails, that module's optional `rollback` hook runs before previously built
  modules stop in reverse dependency order. `stop` runs only for successful builds.
- If `start` fails, the failed module and all successfully built modules stop in reverse
  dependency order.
- `App.initialize` restores scheduler registrations to their pre-initialize checkpoint
  after failure. Resource and native allocations committed by a module are released by its
  rollback hook.
- Shutdown unloads the native plugin host before stopping modules, so plugin callbacks
  cannot outlive their services.
- `ResourceRegistry` owns inserted values, deinitializes them on removal, and validates the
  stored type name for lookup, presence, and removal after hashing the type name.

## Ownership and failure paths

| Subsystem | Owned state | Failure and shutdown behavior |
|---|---|---|
| SDL3 window | SDL video acquisition, native window, `WindowService` | Local `errdefer` owns state until `SdlState` insertion; afterward module rollback releases it. Pre-existing SDL video initialization is not quit by this module. |
| SDL3 gamepads | Gamepad subsystem, connected devices, backend pointers | Failed state insertion quits the subsystem; rollback detaches backends, closes devices, removes state, and quits only an acquired subsystem. |
| Lua and Python | Runtime handle registered in `ScriptingHost` | Failed handle insertion destroys the new runtime; rollback destroys a committed runtime handle. Python also resets a VM if runtime-state allocation fails. |
| Audio and gizmos | Service resources and service bridge | Per-app ownership markers ensure stop removes only resources created by that module. Existing app-owned resources survive. |
| Render 3D | Render service, material registry, default PBR settings | Per-app ownership markers preserve pre-existing resources and remove module-created resources on rollback or stop. |
| Prism and Helios | Typed service resources and compatibility bridges | The bridge points at the same registry-owned value. Failed insertion deinitializes the local service; rollback unregisters the bridge before removing the resource. |

The `App` and its registries must not be moved after services publish pointers into
`ResourceRegistry` values. Remove service bridges before removing their resources. These
rules are covered by the providers' stop ordering and focused rollback/ownership tests.

## Typed Zig plugin API

`App.addPlugin(Plugin)` registers a statically known plugin as a module. `Plugin` must expose
`pub fn build(app: *App) !void`; optional hooks are `start(app) !void`, `stop(app) void`, and
`rollback(app) void`. The type name is the plugin identity, duplicate types return
`DuplicateModule`, and plugins must be added before initialization. Use `rollback` to release
state committed by a failed `build`; `stop` handles successfully built state.

## Capability inventory retained for dynamic resolution

Text capability IDs remain where a provider may be selected, replaced, or supplied through
the extension ABI, and where an optional subsystem is discovered:

| Capability family | Why dynamic resolution remains |
|---|---|
| `engine.window/1`, `engine.input/1`, `engine.input.state/1`, `engine.input.gamepad_provider/1`, `engine.input.haptics/1` | Headless, SDL3, and extension providers implement interchangeable platform/input contracts. |
| `engine.graphics.device/1` | Software/headless and wgpu providers publish the common graphics service; renderers register against the active provider. |
| `engine.audio/1`, `engine.audio.backend/1`, `engine.physics/1`, `engine.physics.backend/1` | Core services and selectable backend providers remain independently replaceable. |
| `engine.script.host/1` and `engine.script.runtime.*` | The host accepts independently supplied language runtimes. |
| `engine.scene.2d/1` | Camera setup optionally orders its update after scene transform propagation. |
| UI, diagnostics, remote, testing, formats, and tooling capabilities | These are package boundaries consumed by independently enabled integrations or extensions. |

The in-tree published capability IDs retained by the registry are:

```text
engine.assets/1                 engine.audio/1                  engine.audio.backend/1
engine.camera/1                 engine.dev_tools.profiler/1     engine.format.json/1
engine.format.toml/1            engine.gizmos/1                 engine.graphics.device/1
engine.input/1                  engine.input.gamepad_provider/1 engine.input.haptics/1
engine.input.state/1            engine.input_focus/1            engine.log/1
engine.physics/1                engine.physics.backend/1        engine.picking/1
engine.prefab/1                 engine.remote/1                 engine.render.2d/1
engine.render.3d/1              engine.render.helios/1          engine.render.prism/1
engine.scene.2d/1               engine.script.host/1            engine.script.runtime.lua/1
engine.script.runtime.python/1  engine.shapes/1                 engine.state/1
engine.testing.capture/1        engine.testing.driver/1         engine.tooling.file_watcher/1
engine.ui.theme/1               engine.ui.tree/1                engine.ui.widgets/1
engine.window/1
```

This list includes capabilities published for compatibility and extensions; it does not
claim that every ID is dynamically queried by an in-tree module. Current direct lookups for
known dependencies are `engine.graphics.device/1` (renderers), `engine.input/1` (input
state adapter), and the optional `engine.scene.2d/1` (camera scheduling). These calls stay
dynamic at provider/optional-integration boundaries.

Prism and Helios use typed `ResourceRegistry` access for their internal service values;
Helios retains its Prism dependency declaration for lifecycle ordering and compatibility.
The public service bridge remains available to plugins. The graphics, window, input, audio,
and physics capability families stay dynamic because their providers are real extension
points, rather than internal names that can be safely hard-coded.

## Verification record

- `zig build test --summary all`: 118/118 build steps succeeded and 67 tests ran in this
  invocation; test steps served from the Zig cache were compiled and validated in earlier
  Phase 1 verification.
- `zig build run-headless`: completed the sample simulation with 1,000 entities over 10
  frames.
- `python3 tools/ci/check_architecture.py --self-test`: all 19 guard cases passed;
  `check_architecture.py` reported zero violations.
- Focused tests cover deterministic module order, build rollback, typed plugin lifecycle,
  resource ownership, and subsystem bootstrap.
- `python3 tools/ci/check_architecture.py`: no architecture violations.
- Native ABI and plugin host test targets remain part of the package test graph; no ABI
  header or ABI version changed in this phase.

The desktop `visual-3d` target compiled and linked with local SDL3 3.4.20 and the pinned
wgpu-native SDK. Its run wrapper then looked for `zig-out/bin/visual-3d.exe` on Linux, so
the demo did not launch. SDL3 was configured with dummy/offscreen drivers, and this did not
validate a real desktop window or GPU presentation.

The dependency manifest was temporarily pointed at local cached test inputs because Zig's
remote package fetch returned `HttpConnectionClosing`. The original pinned manifest is
restored and no dependency override is part of this change.
