# Integrated Engine Phase 3: Simulation, Platform, Assets, and Diagnostics

## Intent and reason

Phase 3 integrates the non-rendering parts of the SDK while removing duplicate input
authority. Before this phase, SDL and the window contract owned keyboard and mouse state,
while `input` copied a snapshot into separate resources once per frame. A press followed by
a release during one SDL poll could disappear from the copied state. The default headless
bundle also omitted prefab and core physics registration even though both contracts were
already part of the SDK.

## Completed checklist

- [x] `window.InputService` is the canonical keyboard, mouse, pointer, wheel, modifier,
  text, and cursor state. `input.KeyInput`, `MouseInput`, motion, and scroll resources are
  typed read/injection views over that service; they no longer own copied state.
- [x] SDL input preserves key and mouse down/up edges in the same frame and records ordered
  digital transitions. `beginFrame()` clears edges and accumulated deltas before event
  polling. Those edges remain visible through all fixed-update steps in that rendered frame.
- [x] SDL focus loss releases held keys/buttons and clears modifiers. Gamepad disconnect
  clears held buttons, axes, touchpad state, and identity while preserving release edges.
- [x] Synthetic input remains available through `InputService` without SDL. Tests cover
  rapid press/release, held state across frames, pointer/wheel values, four fixed steps,
  focus-loss cleanup, and gamepad disconnect cleanup.
- [x] Camera, picking, editor systems, and visual examples read the new input views. UI and
  runtime compatibility consumers still read the same underlying `InputService` state.
  `syncInputSystem` remains as a compatibility function but only polls gamepads; the module
  no longer registers a keyboard/mouse copy system.
- [x] The integrated headless default bundle registers prefab and the backend-neutral
  physics contract alongside assets and scene. The bundle test captures and restores a
  scene snapshot and checks prefab/physics services without SDL3 or wgpu.
- [x] Desktop bootstrap now composes those same backend-neutral simulation, scene, prefab,
  asset, audio, state, and scripting modules alongside its SDL3/wgpu providers. Input and
  camera modules are registered once in each profile.
- [x] Existing persistent entity IDs, scene schemas, prefab formats, and serialization
  versions were preserved. Existing scene, prefab, asset, JSON, and TOML tests remain in the
  test graph; no migration was needed.
- [x] Headless core and SDK paths remain free of SDL3/wgpu imports. `run-headless` and the
  integrated headless snapshot test execute without native graphics providers.
- [x] Diagnostics remain layered: core logging/diagnostics stay in the SDK; frame profiling
  and remote inspection remain optional. The editor's remote adapter remains unchanged.
- [x] Benchmarks for ECS, scheduler, scene transforms, command buffers, UI, events, and JSON
  completed. This run verifies the benchmark target; its timings are environment-specific
  and are not claimed as a before/after performance comparison.
- [x] No source-directory moves were needed. The existing `packages/` contracts are already
  re-exported by the integrated SDK; preserving their package boundaries avoids changing
  public imports and persistent identifiers without improving runtime composition.

## Backend policy

The backend-neutral physics service is included in headless composition and remains in no-op
mode until a backend is selected. Jolt and Rapier stay optional providers; neither was
selected as the default because this repository has no shared same-scenario comparison for
stability, performance, platform support, build cost, and distribution.

The audio contract remains available to applications. SDL3 audio and zaudio/miniaudio stay
optional providers; the integrated desktop bootstrap does not silently choose one. Their
format and platform tradeoffs need a common playback/streaming/device-loss comparison before
selecting a single default. Headless composition registers only the backend-neutral audio
service.

## Verification checklist

- [x] Headless `zig build test --summary all`: 118/118 build steps succeeded and 290 tests
  passed.
- [x] Desktop `zig build test -Dzengy-profile=desktop`: 120/120 build steps succeeded;
  4 tests ran and passed. The desktop profile compiled against the local SDL3 and wgpu
  SDKs; no interactive window/GPU session was run.
- [x] Focused `input/core` tests: 5/5 passed.
- [x] Focused `window/core` tests: 2/2 passed.
- [x] `zig build run-headless`: 1,000 entities simulated for 10 frames.
- [x] `zig build run-bench`: completed all registered benchmark cases.
- [x] Architecture guard self-tests (19/19) and repository check passed with zero
  violations.
- [x] Existing package paths and serialized IDs remain unchanged; Zig formatting and
  `git diff --check` pass.

Builds used local cached dependency paths because Zig's remote fetch returned
`HttpConnectionClosing`; the pinned `build.zig.zon` was restored after each run. The desktop
test runner also needed the local SDL3 library directory in `LD_LIBRARY_PATH`. No local
dependency override or library symlink is part of the source changes.
