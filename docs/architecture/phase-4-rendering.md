# Integrated Rendering and UI — Phase 4

## Intent and reason

The intent is to make desktop rendering a standard SDK composition: a shared wgpu device,
2D/3D renderers, Prism, and optional UI/Helios/tooling layers selected through one bootstrap
configuration. Before this work, the editor, runtime, and visual examples each registered
different package lists. Prism and Helios were absent from the desktop bootstrap, while UI
widgets and Plume were registered only by individual applications.

The rendering contracts already shared `GraphicsDeviceService`, its texture store, ordered
frame renderer list, and a single wgpu device. The main integration gap was composition and
default wiring, so this phase preserves existing package boundaries and rendering algorithms.

## Progress checklist

- [x] Added the official desktop renderer composition under `src/bootstrap/renderer.zig`.
- [x] Added typed options for UI/Plume, Helios, and editor tools. Core 2D/3D rendering, wgpu,
  and Prism are registered by the renderer composition; optional layers do not allocate a
  separate graphics device.
- [x] The desktop bootstrap now delegates renderer registration to that composition while
  keeping SDL3 window/input and backend-neutral simulation setup in their existing layers.
- [x] Migrated the runtime, Prism showcase, UI and Plume showcases, and the main camera,
  2D, 3D gizmo, PBR, and gamepad visual examples to the official bootstrap.
- [x] Removed `apps/editor`, its shell/document/remote adapter, tests, examples, and build
  target from active scope as requested. The app is paused and its application-specific code
  is no longer shipped or built.
- [x] Kept the headless profile independent of SDL3 and wgpu; its separate bootstrap file
  does not import the desktop renderer implementation.
- [x] Desktop bootstrap tests cover the shared renderer modules and optional UI/Helios
  configuration.
- [x] `zig build build-wgpu-examples -Dzengy-profile=desktop` compiled the active wgpu examples,
  including the migrated Prism showcase.
- [x] Desktop `zig build install -Dzengy-profile=desktop` compiled and installed the runtime.
  Headless and desktop test targets passed; formatting and the architecture guard passed.
- [ ] Run interactive visual comparisons for 2D, 3D, UI/Plume, PBR, Prism/Helios, resize,
  minimize/restore, and surface loss on an available GPU/display. No visual golden was
  replaced as part of this work.
- [ ] Validate GPU completion and Prism retirement integration against a real submission
  completion signal before claiming completion-aware resource retirement is connected.
- [ ] Complete a runtime capture/offscreen lifecycle pass and report any driver validation
  messages or performance differences against the existing baseline.

The editor removal means the Phase 4 work does not include editor integration or editor
visual regressions. Reintroduce those checks only if an editor application returns to scope.

## Verification notes

Builds used local cached dependency paths because Zig's remote fetch returned
`HttpConnectionClosing`; the pinned `build.zig.zon` was restored after each build. Desktop
test and example builds used the local SDL3 and wgpu SDKs. They validate compilation and CPU
contracts, not a live GPU surface. No source-directory moves were necessary to provide the
integrated composition; packages remain independently reusable for specialized providers.
