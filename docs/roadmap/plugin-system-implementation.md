# Zengy Plugin System Implementation Plan

**Branch:** `feat/plugins-implementation`, based on `staging` commit `4e84d34`.
**Status:** Implementation is complete for the planned plugin-system scope. Debug, ReleaseSafe, real-adapter GPU, CLI consumer, example, and architecture gates passed on Windows with Zig 0.17.1. Remaining items are explicitly deferred with reasons below: compile-fail harness, optional framework feature matrix, unknown opaque payload preservation, generic Prism PassGraph/PBR unification, and same-context device-loss recovery.

## Goal and architecture decisions

Enable game developers and coding agents to compose reusable game architectures from statically linked, typed Zig plugins. Use Zengy's existing ECS, scheduler, resources, events, reflection, assets, UI, renderer, and lifecycle. Gameplay plugins depend on engine APIs; the engine never depends on gameplay plugins.

- A static plugin declares a stable `id` and `build(app)`; optional config and lifecycle hooks are type-checked at compile time.
- `ModuleRegistry` remains the sole lifecycle and ordered-startup/shutdown graph. Plugin-specific metadata/configuration/ownership may supplement it, but must not become a second lifecycle manager.
- Plugin dependencies are declared through Zig types. Resolve dependencies and configuration conflicts before build. Repeated registration with equivalent configuration is idempotent; different configuration for the same ID is an explicit error. Configurable plugins provide `Config.eql(a, b)`; never compare raw struct bytes.
- Static Zig plugins are the default. Dynamic C ABI plugins remain separate and ABI-compatible.
- Runtime tools/panels are authored with the existing public UI APIs and composed by the game. Do not build an engine editor or a general docking/panel host in this effort.
- Rendering extensions integrate with Prism's actual pass graph/backend/resource lifetime; do not add a parallel render graph.
- Use Zig's dependency mechanism (`build.zig.zon`/`zig fetch`) for package dependencies. Plugin metadata must not create a second dependency solver.
- Out of scope: marketplace, hot reload, arbitrary unload during gameplay, a custom package manager, plugins in additional scripting languages, and an editor application/editor-plugin API.

## Phase 0 — Branch, plan, and API audit

- [x] Create this branch from the synchronized `staging` commit.
- [x] Save the phased plan and handoff template.
- [x] Record an ADR describing the plugin/lifecycle boundary and public API decisions.
- [x] Audit current scheduler, asset, reflection, UI, Prism, runtime, and CLI extension seams before exposing new contracts.

**Gate:** no duplicate ECS, scheduler, lifecycle graph, dynamic loader, or renderer graph is proposed.

## Phase 1 — Static plugin foundation

- [x] Require a stable plugin ID and compile-time validate `build` and optional hooks.
- [x] Add typed `addPluginWithConfig`, `hasPlugin`, and plugin state lookup while preserving `addPlugin` ergonomics.
- [x] Store typed configuration safely for deferred lifecycle callbacks; configuration conflicts and recursive composition rollback are tested.
- [x] Define duplicate semantics using stable ID plus `Config.eql`; test identical and conflicting registrations.
- [x] Adapt plugins to `ModuleRegistry` for deterministic build/start/rollback/stop and reverse teardown.
- [x] Publish the API through `zengy`/`engine` as appropriate and document public declarations in English.
- [x] Test duplicate/config conflicts, startup ordering, failed build cleanup, recursive registration rollback, and shutdown.
- [x] Test explicit plugin `start` failure and verify owner cleanup for systems, events, schemas, and plugin-managed resources.
- [ ] **Deferred — compile-fail harness:** the build has no compile-fail test runner. Invalid plugin declarations already fail through compile-time checks; a harness can be added separately without changing runtime behavior.

**Gate:** a small external Zig plugin uses only public engine imports; failed startup leaves no plugin-owned registrations or resources behind.

## Phase 2 — Typed composition and configuration

- [x] Add typed plugin dependency declarations and preflight missing dependency/cycle diagnostics through ModuleRegistry capability edges.
- [x] Add idempotent `ensurePlugin` composition and explicit conflict detection for differing configurations.
- [x] Support plugin groups/frameworks as ordinary composed plugins, not a separate runtime system.
- [ ] **Deferred — optional feature matrix:** typed framework configuration and configuration conflicts are supported, but there is no general conditional-dependency composition API. Each framework should validate its own option combinations before adding optional feature plugins; a generic facility would need an API design pass.
- [x] Test deterministic order, shared dependencies, and configuration conflicts.
- [x] Add plugin-specific missing-provider and dependency-cycle tests through the ModuleRegistry capability graph.

**Gate:** two frameworks may share one plugin instance without silently changing its configuration.

## Phase 3 — Gameplay, scheduler, ownership, and data integration

- [x] Automatically revoke plugin-owned systems, event subscriptions, schemas, and reflection migrations on rollback/shutdown.
- [x] Use the current plugin owner ID for asset importers and invoke importer cleanup during plugin rollback/stop.
- [x] Use the current plugin owner ID for renderer extensions and revoke registrations during plugin rollback/shutdown.
- [x] Document that registration ownership is not exclusive ownership of shared components/resources or entity data.
- [x] Use stable system names/IDs with owner tracking in the existing scheduler while retaining native stages and access validation.
- [x] Add named system sets and set ordering to the existing scheduler without introducing a second schedule.
- [x] Add pre-initialization disable/replace operations; preserve IDs/dependencies and revalidate/recompile the schedule.
- [x] Reuse ECS, resources, events, `TypeRegistry`, and asset infrastructure for plugin features.
- [x] Expose stable serialized schema IDs and version migrations through plugin-owned registration helpers; unknown registered types produce `UnknownSchema`, newer data `SchemaTooNew`, and absent upgrade steps `MissingMigration`.
- [ ] **Deferred — unknown serialized payload preservation:** `skip_unknown` intentionally drops unknown payloads; opaque bytes may contain entity references that cannot be remapped safely without schema metadata.
- [x] Add real validation plugins: Attributes, Inventory, and Navigation, using only the public API (headless sample; navigation is unobstructed Manhattan movement).
- [x] Benchmark direct versus plugin-registered systems and composition/startup at increasing plugin/entity counts; measurements are local observations, not guarantees.

**Gate:** gameplay systems share the engine ECS/scheduler with no per-frame plugin-registry indirection.

## Phase 4 — Renderer extensions and runtime tools UI

- [x] Expose owner-aware Prism render hooks in the renderer-owned extension contract and dispatch them from the real PBR/wgpu command-recording path.
- [x] Validate deterministic hook order, declared resource availability/access rules, duplicate IDs, and invalid resource declarations before callbacks execute.
- [x] Keep the PBR view sized to the frame target and test resize; Prism hooks use renderer-owned attachments and do not claim ownership of plugin-created GPU resources.
- [x] Define example-level ownership/release for plugin-created GPU resources; the Fog of War plugin owns its pipeline objects and releases them on stop, with real-adapter shutdown coverage.
- [ ] **Deferred — same-context device loss:** replacing a GPU device drops stale handles without using the old context, but recovery when the provider retains a failed context is not implemented.
- [ ] **Deferred — graph unification:** route PBR through Prism's compiled `PassGraph`; owner-aware hooks currently record in PBR's production command stream, and the generic graph remains separate.
- [x] Document and demonstrate plugin-authored runtime UI using current UI APIs; do not add an editor host or generic docking system.
- [x] Include examples for animation configuration and random item spawning as ordinary plugin UI/game systems.
- [x] Add Fog of War as a graphical validation plugin with WGSL and a real integrated pass; its example-rooted pixel/lifecycle test runs as part of `test-wgpu-gpu`.

**Gate:** recording-backend tests pass; GPU tests run or explicitly skip without an adapter; graphical extensions have a pixel-level assertion or recorded visual smoke. Do not add `tests/golden/` files to Git.

### Handoff — Phase 4 renderer-owned Prism extensions
- Implementation: [x] owner-aware Prism callbacks now run at four PBR hook points and record through the live `FrameInput` command recorder; GPU attachment declarations are validated before invocation.
- Verification: [x] recording-path/unit coverage and real wgpu PBR coverage passed.
- Commit: pending; no commit made by this slice.
- Public API/behavior added: `prism.registerPluginHook` binds hook ownership to the plugin currently building, revokes that owner's hooks during rollback/shutdown, and supplies the PBR frame recorder, stable view ID/epoch, HDR scene color, and read-only depth where available. Hooks are sorted by hook point, priority, then ID.
- Commands and results (2026-12-02, Windows, Zig 0.17.1): `zig build test --summary all` — 121/121 build steps passed; `zig build test-wgpu-gpu -Doptimize=ReleaseSafe --summary all` — 45/45 tests passed on AMD Radeon(TM) Graphics (Vulkan); `python tools/ci/check_architecture.py` — 0 violations.
- Decisions affecting later phases: PBR keeps its explicit production pass sequence and exposes a renderer-owned insertion contract that shares the same recorder; it does not introduce a parallel render graph or claim that the existing generic graph executes PBR passes.
- Known limitations/blockers: `PrismService.executeGraphForView` still does not drive production PBR. Generic graph unification and same-context device-loss recovery are deferred; Fog-specific resources are owned and released by the example plugin.
- Next phase and entry criteria: none for this implementation; graph unification and device-loss recovery require separate renderer/API work.

### Handoff — Fog of War extension example
- Implementation: [x] complete; verification passed in the integrated GPU gate.
- Commit: pending.
- Public API/behavior added: `examples/plugins/fog-of-war/` owns a WGSL full-screen mask and owner-scoped PBR hook, and is included in `run-visual-prism`. Its example-rooted GPU test checks rendered pixels and shutdown cleanup without making `src/` tests import example code.
- Verification command: `zig build test-wgpu-gpu -Doptimize=ReleaseSafe --summary all` — passed 45/45 engine GPU tests and the Fog test on AMD Radeon(TM) Graphics/Vulkan; standalone `zig build test-fog-of-war-gpu -Doptimize=ReleaseSafe --summary all` also ran as part of that target.
- Known limitation: same-context device-loss recovery is not supported; replacing the device drops stale handles without invoking the old context.
- Next phase: none for this example; same-context device-loss recovery remains separately deferred.

## Phase 5 — Distribution, CLI, and compositional proof

- [x] Define and validate the supported `zengy.plugin.toml` subset for identity, compatibility, entrypoints, and descriptive capabilities; keep dependency resolution in Zig manifests.
- [x] Add non-destructive CLI scaffolding, deterministic local listing, metadata validation, and info commands. Scaffolding refuses an existing destination and does not edit build manifests.
- [x] Add plugin build/test, local `.path` and Git installation, and removal workflows with explicit source-editing semantics.
- [x] Enforce one-way architecture in `tools/ci/check_architecture.py`: plugins may depend on public engine APIs; engine/product code may not import gameplay plugins.
- [x] Document that native plugins execute with process privileges and that ABI C plugins remain separate.
- [x] Complete the headless RTS Foundation composition with Attributes, Navigation, Selection, Formation, Orders, and system replacement; provide the graphical Fog of War proof as the separate plugin example in Phase 4.
- [x] Build a top-down example that reuses Attributes, Inventory, and Navigation independently of the RTS framework.
- [x] Write user/AI-facing guides for API, lifecycle, configuration, dependencies, extension points, limitations, and executable examples.

**Gate:** an external project fetches and registers a plugin through Zig dependencies; examples rely only on public APIs.

## Verification matrix

Run relevant commands per phase and record exact output/date/environment in the handoff:

- `zig build test --summary all`
- `zig build test -Doptimize=ReleaseSafe --summary all`
- `zig build run-headless`
- `zig build test-wgpu-gpu -Doptimize=ReleaseSafe` and desktop example builds/smokes (record adapter skips)
- CLI tests and sandbox project tests for install, local path, and Git dependency flows
- `python tools/ci/check_architecture.py` and `python tools/ci/check_architecture.py --self-test`
- C ABI tests and C plugin build/integration; verify `include/engine_extension.h` ABI version/field layout is unchanged
- Local capture checks only where local ignored goldens exist; never commit golden baselines or generated binaries
- Benchmarks for registration/composition, scheduler, ECS, startup/shutdown, and navigation; compare against direct engine systems

Final acceptance requires every in-scope gate to be verified or explicitly marked deferred with a reason and handoff. Do not claim benchmark targets without measurements.

## Handoff template (copy at each phase boundary)

### Handoff — Phase N: <name>
- Implementation: [ ] complete
- Verification: [ ] passed
- Commit: `<sha or pending>`
- Public API/behavior added:
- Commands and results (including skips):
- Decisions affecting later phases:
- Known limitations/blockers:
- Next phase and entry criteria:

The handoffs below record intermediate implementation checkpoints. The **Final plugin-system implementation** handoff is authoritative for current status; earlier “next phase” items were completed or explicitly deferred afterward.

## Initial handoff

### Handoff — Phase 0: Branch and plan
- Implementation: [x] complete
- Verification: [x] API audit and ADR complete
- Commit: pending
- Public API/behavior added: none
- Commands and results: branch created from local `staging` at `4e84d34`; workspace was clean before branch creation.
- Decisions affecting later phases: see “Goal and architecture decisions”.
- Known limitations/blockers: current `App.addPlugin` is a basic adapter over `ModuleRegistry`; this roadmap extends that base.
- Next phase and entry criteria: complete focused foundation failure tests, then implement typed composition.

### Handoff — Phase 1: Static plugin foundation (partial)
- Implementation: [ ] complete
- Verification: [x] current suite passed
- Commit: pending
- Public API/behavior added: stable IDs; typed config with `Config.eql`; idempotent registration; configuration conflict error; plugin state queries; config cleanup through ModuleRegistry rollback/stop callbacks.
- Commands and results: `zig build test --summary all` — 252/252 tests passed; `python tools/ci/check_architecture.py` — 0 violations; `git diff --check` — passed.
- Decisions affecting later phases: ModuleRegistry owns lifecycle ordering; plugin callbacks retrieve typed configuration from a ResourceRegistry record.
- Known limitations/blockers: no compile-fail harness for invalid hook contracts; dedicated tests still needed for config cleanup on failed build and the full start/rollback matrix. Ownership, dependency composition, and runtime extensions are not implemented yet.
- Next phase and entry criteria: complete focused foundation failure tests and review API before implementing typed dependency composition.

### Handoff — Phase 2: Typed composition (partial)
- Implementation: [ ] complete
- Verification: [x] dependency registration/order test passed
- Commit: pending
- Public API/behavior added: `dependencies = .{ PluginType }`; dependencies auto-register and become ModuleRegistry capability edges; `ensurePlugin` keeps an already-selected dependency configuration.
- Commands and results: `zig build test --summary all` — 252/252 tests passed.
- Decisions affecting later phases: typed dependencies use the existing module capability DAG and lifecycle; recursive dependency cycles are rejected by existing graph validation.
- Known limitations/blockers: test coverage still needs shared dependencies across multiple frameworks, explicit cycle through plugin type declarations, config conflict via `ensurePlugin`, and optional feature combinations. Missing dependencies are automatically composed for declared Zig type dependencies.
- Next phase and entry criteria: extend tests for composition edge cases, then add plugin ownership and scheduler mutation APIs.

### Handoff — Scheduler ownership slice
- Implementation: [x] API implemented
- Verification: [x] scheduler and full test suite passed
- Commit: pending
- Public API/behavior added: `SystemDescriptor.owner_id`; App assigns the active plugin's stable owner ID; `App.disableSystem`/`replaceSystem` are pre-initialization only; scheduler removes plugin-owned systems during rollback/shutdown.
- Commands and results: `zig build test --summary all` — 255/255 tests passed (117/117 build steps); architecture checker — 0 violations; `git diff --check` — passed.
- Decisions affecting later phases: system `name` remains its stable ID; removal/replacement invalidate scheduler graph and parallel batch caches.
- Known limitations/blockers: typed `SystemSets` deferred pending a concrete consumer; asset importer cleanup still uses the existing subsystem owner API and must be called by plugin stop hooks.
- Next phase and entry criteria: add composition edge-case tests, then validate CLI distribution and runtime plugin tools UI.

### Handoff — Gameplay validation plugins
- Implementation: [x] complete
- Verification: [x] passed
- Commit: pending
- Public API/behavior added: `examples/gameplay-plugins/` composes Attributes, Inventory, and Navigation through ordinary static plugins and a framework plugin. Attributes clamp health and publish change events; inventory uses stable first-fit slots; navigation advances along an unobstructed Manhattan route.
- Commands and results: `zig build test-gameplay-plugins --summary all` — 3/3 tests passed; `zig build run-gameplay-plugins --summary all` — completed and reached `(2, 1)`.
- Decisions affecting later phases: this is a small deterministic composition proof, not a general inventory format or obstacle-aware pathfinding implementation.
- Known limitations/blockers: no serialization contract, obstacle map, or pathfinding algorithm is provided by this sample.
- Next phase and entry criteria: broaden external package/distribution proof and larger RTS composition after renderer and CLI extension work.

### Handoff — Scheduler system sets
- Implementation: [x] complete
- Verification: [x] `zig build test --summary all` passed (121/121 build steps; 64/64 tests).
- Commit: pending
- Public API/behavior added: `scheduler.SystemSet("id")` provides a compile-time named set ID; `SystemDescriptor.sets`, `before_sets`, and `after_sets` associate systems with sets and create ordering edges in the existing stage graph. `Scheduler.hasSystemInSet` queries membership.
- Commands and results: `zig build test --summary all` — 121/121 steps succeeded; 64/64 tests passed.
- Decisions affecting later phases: set ordering compiles to ordinary scheduler edges, so cycle detection and execution ordering continue through the existing schedule.
- Known limitations/blockers: set identifiers are namespaced strings; ordering applies within one stage. Referencing an empty/undeclared set returns `UnknownSystemSet`, and references whose members exist only in another stage return `InvalidCrossStageDependency`.
- Next phase and entry criteria: use named sets in gameplay plugin examples where phase composition benefits from grouping.

### Handoff — Community plugin architecture guard
- Implementation: [x] complete
- Verification: [x] checker self-tests and repository check passed.
- Commit: pending
- Public API/behavior added: `check_architecture.py` recognizes `plugins/<name>/` as consumer code. Plugin build modules may depend on the public `engine`/`zengy` module roots and modules within their own plugin. They cannot depend on internal engine source modules, other product layers, or another plugin. Engine and product layers cannot depend on gameplay plugins.
- Commands and results: `py -3 tools/ci/check_architecture.py --self-test` — all 30 cases passed; `py -3 tools/ci/check_architecture.py` — 0 violations.
- Decisions affecting later phases: external/third-party module roots remain external to the repository layer graph; plugin roots are not added to the engine build or shipped module set by this change.
- Known limitations/blockers: plugin build modules must have source roots under `plugins/<name>/` for the guard to classify them as plugin code.
- Next phase and entry criteria: use this guard when adding an independently developed plugin fixture or external consumer project.

### Handoff — Plugin-authored runtime UI proof
- Implementation: [x] complete
- Verification: [x] focused tests and install build passed
- Commit: pending
- Public API/behavior added: `examples/plugins/runtime-ui/plugin.zig` owns markup/tree construction and UI action handling through `buildRuntimeUi`; `main.zig` composes the plugin, services, and visual loop. The plugin exposes animation-rate controls and deterministic random ECS item spawning, with a plugin-owned update system advancing item phase.
- Commands and results (2026-12-02, Windows, Zig 0.17.1): `zig build test-plugin-tools --summary all` — 2/2 tests passed; `zig build install --summary all` — 56/56 build steps passed, including `plugin-tools`.
- Decisions affecting later phases: runtime UI is authored by the feature plugin with the existing `ui_markup` and `ui_core` APIs; no editor host or general panel registry was introduced.
- Known limitations/blockers: spawned item animation data is advanced in ECS but this example reports item count in the UI rather than drawing the items; it is a plugin composition/UI proof, not an editor or renderer-extension demo.
- Next phase and entry criteria: continue Prism/renderer extension ownership work and broader CLI distribution workflows; preserve this panel as an example of ordinary plugin-authored runtime UI.

### Handoff — Plugin implementation continuation (2026-12-02)
- Implementation: [x] static composition, ownership cleanup, gameplay validation example, CLI metadata/scaffold/list, public guide, runtime UI proof, and architecture guard completed.
- Verification: [x] Debug, ReleaseSafe, headless, CLI, architecture, and focused plugin targets passed.
- Commit: pending; no commit or push made.
- Public API/behavior added: recursive `App.addPlugin` composition now rolls back every plugin/config it registered if a later dependency conflicts; asset importer ownership cleanup uses `App.registerPluginCleanup`; scheduler sets compile to ordinary scheduler edges; CLI supports `plugin new`, `list`, `info`, and `validate`.
- Commands and results (Windows, Zig 0.17.1): `zig build test --summary all` — 121/121 build steps and 258/258 tests passed; `zig build test -Doptimize=ReleaseSafe --summary all` — 121/121 steps and 300/300 tests passed; `zig build run-headless` — 1000 entities over 10 frames; `zig build run-cli --summary all` — 3/3 steps, doctor status OK; `py -3 tools/ci/check_architecture.py --self-test` — 30/30 passed; repository architecture check — 0 violations; `zig build test-gameplay-plugins --summary all` — 3/3; gameplay example reached `(2, 1)`; `zig build test-plugin-tools --summary all` — 2/2; `zig build install --summary all` — 56/56; CLI focused tests — 6/6; `git diff --check` — passed before final roadmap edits.
- Decisions affecting later phases: plugin metadata remains descriptive; Zig manifests remain the only dependency resolver. Community plugin source roots are consumers and can import only the public `engine`/`zengy` modules and their own local modules.
- Known limitations/blockers: the production PBR renderer bypasses Prism's compiled graph, and its current wgpu hooks are no-ops without encoder/resource access. CLI build/test/install/remove workflows, an external fetch/install proof, RTS Foundation, top-down reuse example, obstacle-aware navigation, benchmarks, compile-fail/start-failure tests, and serialized unknown-component preservation remain incomplete. These are not represented as implemented.
- Next phase and entry criteria: first route production PBR passes through Prism or provide a renderer-owned recorder/resource-access contract; then implement and validate owner-aware GPU extensions and Fog of War. Separately finish the Zig dependency-backed CLI workflows and add RTS/top-down examples after their rendering/gameplay prerequisites are available.

### Handoff — Top-down, RTS core, serialization, and benchmark continuation
- Implementation: [x] top-down consumer example, headless RTS composition/replacement proof, plugin schema/migration helpers, and direct-vs-plugin benchmark cases added.
- Verification: [x] focused top-down/RTS/gameplay targets and ReleaseFast benchmark completed.
- Commit: follow-up changes after `2b040e4` are pending.
- Public API/behavior added: `App.registerPluginSchema` and `registerPluginMigration` infer the active plugin owner. A game can compose Attributes/Inventory/Navigation outside `GameplayFoundation`; `RtsFoundation` composes selection, formation, orders, and replaces the stable `rts.orders.resolve` system before startup.
- Commands and results (Windows, Zig 0.17.1): `zig build test-top-down-game --summary all` — 1/1; `zig build run-top-down-game --summary all` — health 55, item 3, position `(3, -1)`; `zig build test-rts-foundation --summary all` — 1/1; `zig build run-rts-foundation --summary all` — order target `(2, 1)`; `zig build test-gameplay-plugins --summary all` — 3/3; `zig build run-bench -Doptimize=ReleaseFast --summary all` — 4/4 steps.
- Benchmark observations (one Windows ReleaseFast run; milliseconds; not performance guarantees):

  | Systems | Entities | Direct register/start | Plugin compose/build-start | 100 direct frames | 100 plugin frames |
  |---:|---:|---:|---:|---:|---:|
  | 10 | 0 | 0.014 / 0.010 | 0.022 / 0.024 | 0.010 | 0.010 |
  | 50 | 0 | 0.023 / 0.007 | 0.086 / 0.087 | 0.023 | 0.025 |
  | 100 | 0 | 0.037 / 0.006 | 0.125 / 0.107 | 0.041 | 0.042 |
  | 10 | 1,000 | 0.002 / 0.002 | 0.005 / 0.004 | 0.009 | 0.010 |
  | 50 | 1,000 | 0.013 / 0.003 | 0.019 / 0.048 | 0.023 | 0.025 |
  | 100 | 1,000 | 0.026 / 0.005 | 0.094 / 0.044 | 0.042 | 0.042 |

- Decisions affecting later phases: serialization preserves stable namespace/name IDs and v1→v2 migrations. Unknown payload preservation remains deferred because references inside opaque bytes cannot be remapped without schema metadata.
- Known limitations/blockers: the RTS proof does not include graphical Fog of War; navigation remains unobstructed Manhattan movement. Benchmark measurements need repeated runs on target hardware before being used as a regression threshold.
- Next phase and entry criteria: complete actual wgpu extension dispatch before adding Fog of War; finish CLI build/test and Zig-dependency install/remove flows, including a fresh scaffold round trip.

### Handoff — Final plugin-system implementation (2026-12-02)
- Implementation: [x] planned in-scope work complete; [x] remaining deferrals are listed with reasons above.
- Verification: [x] passed on Windows with Zig 0.17.1 and AMD Radeon(TM) Graphics/Vulkan.
- Commit: pending final commit and push on `feat/plugins-implementation`.
- Public API/behavior added: static typed plugin composition and lifecycle ownership; schema/migration helpers; Prism production PBR hooks; Fog of War example; CLI scaffold/build/test/add-engine/install/remove workflows; plugin demos are grouped under `examples/plugins/`, while reusable generic gameplay plugins remain under `examples/gameplay-plugins/`.
- Commands and results:
  - `zig build test --summary all` — 121/121 steps, 262/262 tests passed.
  - `zig build test -Doptimize=ReleaseSafe --summary all` — 121/121 steps, 274/274 tests passed.
  - `zig build test-wgpu-gpu -Doptimize=ReleaseSafe --summary all` — 45/45 GPU tests plus the Fog test passed on AMD Radeon(TM) Graphics/Vulkan.
  - `zig build build-wgpu-examples --summary all` — 38/38 steps passed; `zig build install --summary all` — 60/60 steps passed.
  - `zig build test-gameplay-plugins test-top-down-game test-rts-foundation run-headless run-cli --summary all` — 15/15 steps, 5/5 tests passed; headless run simulated 1,000 entities over 10 frames and CLI doctor reported OK.
  - `zig build run-top-down-game run-rts-foundation test-plugin-tools --summary all` — 9/9 steps, 2/2 tests passed; examples reported health 55/item 3/position `(3, -1)` and RTS order target `(2, 1)`.
  - `zig test tools/cli/plugin_commands.zig` — 12/12; `zig build cli --summary all` — 3/3. Isolated consumer round trip passed scaffold, local engine `.path`, metadata validation, plugin build/test, local plugin install, consumer import/build via `dependency(...).module("plugin")`, and removal. Git install/removal also passed with `z-toml` v0.4.1, resolved to commit `53d891af838b13bbe727a0f20030aea19a1233ce`.
  - `py -3 tools/ci/check_architecture.py --self-test` — 30/30; repository architecture check — 0 violations; `git diff --check` passed before final documentation edits.
- Decisions affecting later phases: Zig remains the dependency resolver; local dependencies are written as relative `.path` entries and Git URLs use `zig fetch`. Plugin demo code is not imported by engine test sources.
- Known limitations/blockers: compile-fail harness, general conditional plugin composition, unknown opaque serialized payload preservation, generic PassGraph/PBR unification, and same-context GPU device-loss recovery are deferred with rationale in the relevant phase sections. The native C ABI header is unchanged.
- Next phase and entry criteria: none for the current plugin-system plan. Reopen only for one of the explicitly deferred renderer/serialization/composition items.
