# Optional Engine Packages (`packages/`)

`packages/` contains modular capabilities built on the minimal headless core (`@import("engine")`). The integrated facade (`@import("zengy")`) re-exports these namespaces for applications that want one SDK import; they do not need to be installed one by one.

**Architectural Rule:** `src/core/` **never** imports anything from `packages/`. Applications choose a supported profile with `zengy.bootstrap.registerModules(...)`; custom compositions can still register individual modules. Community packages can replace providers by implementing the same capability contract. The CLI catalog is reserved for independent native plugin packages, not SDK namespaces.

## Layout

Related packages are grouped by category; the public package name used by `zengy add` is unchanged (for example `zengy add physics-jolt` installs `packages/physics/jolt/`).

| Category | Directories |
|---|---|
| `physics/` | `core` (contract), `jolt`, `rapier` |
| `ui/` | `core`, `markup`, `widgets`, `plume` |
| `window/` | `core`, `sdl3` |
| `graphics/` | `core`, `wgpu` |
| `scripting/` | `host`, `lua`, `python` |
| `render/` | `2d`, `3d`, `text` |
| `audio/` | `core`, `sdl3`, `zaudio` |
| `input/` | `core`, `haptics`, `sdl3` |
| `formats/`, `tooling/` | format adapters and file watcher |
| `flat` | `assets`, `scene`, `prefab`, `gizmos`, `shapes`, `dev-tools`, `picking`, `remote`, `log`, `state`, `camera`, `testing`, `default-plugins` |

## Package Catalog

| Package | Module ID | Capability Provided | Description |
|---|---|---|---|
| [`window/core/`](window/core/src/window.zig) | `official.window` | `engine.window/1`, `engine.input/1` | Window lifecycle, DPI/resize events, and keyboard/mouse input state. |
| [`window/sdl3/`](window/sdl3/src/window_sdl3.zig) | `official.window.sdl3` | `engine.window/1`, `engine.input/1` | Native SDL3 window, OS event loop, DPI scaling, and keyboard/mouse input. |
| [`graphics/core/`](graphics/core/src/graphics.zig) | `official.graphics` | `engine.graphics.device/1` | Render targets, draw command lists (`clear`, `rect`, `text`), and `present()`. |
| [`graphics/wgpu/`](graphics/wgpu/src/graphics_wgpu.zig) | `official.graphics.wgpu` | `engine.graphics.device/1` | wgpu-native provider: surface/swapchain, the neutral `GpuDevice`, capture and capability detection. |
| [`render/text/`](render/text/src/text.zig) | `official.text` | — | Embedded 8x8 ASCII bitmap font atlas, glyph UVs, text measurement, and quad emission. |
| [`render/2d/`](render/2d/src/render_2d.zig) | `official.render.2d` | `engine.render.2d/1` | `Sprite`, `Visibility`, and `.render_extract` 2D batch extraction (powered by `official.camera`). |
| [`camera/`](camera/src/camera.zig) | `official.camera` | `engine.camera/1` | Unified 2D/3D `Camera`, `Projection`, `Viewport`, `RenderTarget`, `RenderLayers`, `Frustum`, `FreeCamera`, and `viewportToWorld` ray picking. |
| [`input/core/`](input/core/src/input.zig) | `official.input` | `engine.input.state/1` | Bevy-style `KeyCode`, `ButtonInput(T)`, `GamepadButton` (D-Pad/face/touchpad), `GamepadAxis`, `Gamepads`, `AccumulatedMouseMotion`, and `AccumulatedMouseScroll`. |
| [`input/haptics/`](input/haptics/src/haptics.zig) | `official.input.haptics` | `engine.input.haptics/1` | Agnostic controller dual-motor rumble and L2/R2 trigger haptics contract (`HapticService`). |
| [`input/sdl3/`](input/sdl3/src/input_sdl3.zig) | `official.input.sdl3` | `engine.input.gamepad_provider/1` | SDL3 `SDL_Gamepad` & PS5 DualSense rumble/trigger hardware provider. |
| [`ui/core/`](ui/core/src/ui_core.zig) | `official.ui.core` | `engine.ui.tree/1` | Syntax-agnostic retained `UiTree`, flex layout, O(1) ID index, focus, and hit testing. |
| [`ui/markup/`](ui/markup/src/ui_markup.zig) | `official.ui.markup` | — | Official HTML-like markup parser compiling into `UiTree` IR. |
| [`scripting/host/`](scripting/host/src/scripting_host.zig) | `official.script.host` | `engine.script.host/1` | Language-agnostic Scripting Host Protocol (SHP) and handle-based `ScriptEngineBridge`. |
| [`scripting/lua/`](scripting/lua/src/scripting_lua.zig) | `official.script.lua` | `engine.script.runtime.lua/1` | Real embedded **Lua 5.5** VM (`zlua`) registered with `ScriptingHost`. |
| [`scripting/python/`](scripting/python/src/scripting_python.zig) | `official.script.python` | `engine.script.runtime.python/1` | **PocketPy v2.2.0** (Python subset, vendored in `packages/scripting/python/third_party/pocketpy`) runtime, one VM per `ScriptingHost` runtime, registered with `ScriptingHost`. |
| [`assets/`](assets/src/assets.zig) | `official.assets` | `engine.assets/1` | URI-cached asset registry, priority-ordered importers, and owner-scoped unload. |
| [`scene/`](scene/src/scene.zig) | `official.scene` | `engine.scene.2d/1` | 2D transform hierarchy (`Transform2D`, `Parent`), O(N) `.post_update` propagation, scene graph v1 (`scene.graph`: child lists, `reparent`, despawn policies), and `SceneSnapshot`. |
| [`prefab/`](prefab/src/prefab.zig) | `official.prefab` | `engine.prefab/1` | Portable `Prefab` entity trees (stable type ids, versioned encoded components), field overrides, atomic batch `instantiate`, and a `PrefabLibrary` resource. |
| [`render/3d/`](render/3d/src/render_3d.zig) | `official.render.3d` | `engine.render.3d/1` | 3D transform/mesh components (`Transform3D`, `MeshRef`) and `.render_extract` draw extraction (powered by `official.camera`). |
| [`render/prism/`](render/prism/src/prism.zig) | `official.render.prism` | `engine.render.prism/1` | Prism modular rendering orchestration: `ViewRegistry`, `PassGraph`, `PipelineCacheKey`, `RetirementQueue`, and headless `RecordingBackend`. |
| [`render/helios/`](render/helios/src/helios.zig) | `official.render.helios` | `engine.render.helios/1` | Helios optional hybrid indirect illumination: SSGI Hi-Z traversal, `WorldRadianceCache`, and energy-conserving probe/sky fallback. |
| [`gizmos/`](gizmos/src/gizmos.zig) | `official.gizmos` | `engine.gizmos/1` | Immediate-mode 3D debug & editor gizmos (`line`, `ray`, `arrow`, `cuboid`, `axes`, `circle`, `sphere`, `grid`) with depth-tested and X-ray layers. |
| [`shapes/`](shapes/src/shapes.zig) | `official.shapes` | `engine.shapes/1` | Procedural 3D mesh primitives (`Plane`, `Cuboid`, `Sphere`, `Capsule`, `Cylinder`, `Torus`, `Cone`) with UVs and tangents. |
| [`dev-tools/`](dev-tools/src/dev_tools.zig) | `official.dev_tools` | `engine.dev_tools.profiler/1` | Per-pass frame profiler (`Shadow`, `SSAO`, `Volumetric`, `Forward+`, `Bloom`, `PostFX`) and rolling FPS metrics. |
| [`picking/`](picking/src/picking.zig) | `official.picking` | `engine.picking/1`, `engine.input_focus/1` | Unified UI/2D/3D pointer picking (`PointerEnter`, `PointerLeave`, `PointerDown`, `PointerUp`, `PointerDrag`) and `InputFocus`. |
| [`remote/`](remote/src/remote.zig) | `official.remote` | `engine.remote/1` | JSON-RPC 2.0 remote inspector for live ECS inspection, field mutation, and profiler telemetry. |
| [`log/`](log/src/log.zig) | `official.log` | `engine.log/1` | Configurable subsystem log filtering, ANSI console sink, `std.log` bridge, and pluggable `LogSinkVTable`. |
| [`formats/toml/`](formats/toml/src/toml_format.zig) | `official.format.toml` | `engine.format.toml/1` | TOML v1.1.0 adapter over `z-toml` for manifests and test scenarios. |
| [`formats/json/`](formats/json/src/json_format.zig) | `official.format.json` | `engine.format.json/1` | Dual JSON adapter (`std.json` for small configs, `yyjson` C11 for high-volume payloads). |
| [`tooling/file-watcher/`](tooling/file-watcher/src/file_watcher.zig) | `official.tooling.file_watcher` | `engine.tooling.file_watcher/1` | Filesystem watching adapter over `lookout` for hot reload. |
| [`testing/`](testing/src/testing_sdk.zig) | `official.testing` | `engine.testing.driver/1`, `engine.testing.capture/1` | Deterministic `TestDriver`, strict TOML `Scenario` runner, and offscreen RGBA8 `CaptureService`. |

## Not packages

- SDL3 SDK files (headers, import library, `zengy.toml` runtime fetch) live in [`third_party/sdl3/`](../third_party/sdl3/README.md), not here. Legacy names such as `zengy add window-sdl3` are SDK aliases; a custom native project can pass the local `third_party/sdl3` manifest to `zengy add` when it needs the standalone provisioning hook.
- The editor shell is not shipped or available as an installable package while editor work is paused.

## Module classification

Every public Zig module declared with `b.addModule(...)` in `build/` has exactly one class. `tools/ci/check_architecture.py` verifies classification and checks that installable packages resolve, while SDK namespaces need no separate CLI catalog entry.

- `sdk`: a module shipped and re-exported by the integrated `zengy` facade (including `engine`).
- `installable`: a genuinely independent package users add with `zengy add <catalog name>`; current official entries are optional Jolt and Rapier physics backends.
- `source`: a public Zig module that needs a third-party Zig/C dependency declared in `build.zig.zon`, so it is used from the repository (or the Zig package) and is not offered by `zengy add`.
- `internal`: an implementation detail of another package or SDK bootstrapping; not a supported import.

The manifest-driven runtime is an application, not an SDK module. Third-party dependencies (`z_toml`, `lookout`, `yyjson`, `lua_c`, `zaudio`, `sdl3_win64`, PocketPy, SDL3 headers) are declared in `build.zig.zon` or under `third_party/`.

| Module | Class | Catalog name |
|---|---|---|
| `engine` | sdk | |
| `zengy` | sdk | |
| `bootstrap_runtime` | internal | |
| `window` | sdk | |
| `window_sdl3` | sdk | |
| `graphics` | sdk | |
| `graphics_wgpu` | sdk | |
| `wgpu_gpu` | internal | |
| `draw_2d` | internal | |
| `gpu_3d` | internal | |
| `ui_core` | sdk | |
| `ui_markup` | sdk | |
| `ui_widgets` | sdk | |
| `ui_plume` | sdk | |
| `scripting_host` | sdk | |
| `scripting_lua` | sdk | |
| `scripting_python` | sdk | |
| `assets` | sdk | |
| `scene` | sdk | |
| `prefab` | sdk | |
| `physics` | sdk | |
| `toml_format` | source | |
| `json_format` | source | |
| `file_watcher` | source | |
| `testing_sdk` | sdk | |
| `default_plugins` | sdk | |
| `input` | sdk | |
| `input_haptics` | sdk | |
| `input_sdl3` | sdk | |
| `camera` | sdk | |
| `state` | sdk | |
| `audio` | sdk | |
| `audio_sdl3` | sdk | |
| `audio_zaudio` | source | |
| `render_2d` | sdk | |
| `render_3d` | sdk | |
| `prism` | sdk | |
| `helios` | sdk | |
| `text` | sdk | |
| `gizmos` | sdk | |
| `shapes` | sdk | |
| `dev_tools` | sdk | |
| `picking` | sdk | |
| `remote` | sdk | |
| `log` | sdk | |
