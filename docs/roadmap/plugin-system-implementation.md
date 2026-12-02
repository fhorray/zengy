# Zengy Plugin System Implementation Plan

**Branch:** `feat/plugins-implementation`, based on `staging` commit `4e84d34`.
**Status:** Static plugin foundation, gameplay composition, CLI metadata/scaffolding, and architecture/UI proofs are implemented. Full distribution, RTS/top-down samples, and actual Prism GPU pass execution remain deferred; see the latest handoff.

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
- [ ] Add compile-fail tests for invalid contracts and explicit plugin start-hook failure cases.

**Gate:** a small external Zig plugin uses only public engine imports; failed startup leaves no plugin-owned registrations or resources behind.

## Phase 2 — Typed composition and configuration

- [x] Add typed plugin dependency declarations and preflight missing dependency/cycle diagnostics through ModuleRegistry capability edges.
- [x] Add idempotent `ensurePlugin` composition and explicit conflict detection for differing configurations.
- [x] Support plugin groups/frameworks as ordinary composed plugins, not a separate runtime system.
- [ ] Keep optional features explicit in framework configuration and reject invalid dependency combinations before initialization.
- [x] Test deterministic order, shared dependencies, and configuration conflicts.
- [ ] Add plugin-type-specific cycle and missing dependency tests; generic ModuleRegistry behavior remains covered separately.

**Gate:** two frameworks may share one plugin instance without silently changing its configuration.

## Phase 3 — Gameplay, scheduler, ownership, and data integration

- [x] Automatically revoke plugin-owned systems, event subscriptions, schemas, and reflection migrations on rollback/shutdown.
- [x] Use the current plugin owner ID for asset importers and invoke importer cleanup during plugin rollback/stop.
- [ ] Use the current plugin owner ID for renderer extensions and revoke registrations during plugin stop (deferred with the Prism production-path integration).
- [x] Document that registration ownership is not exclusive ownership of shared components/resources or entity data.
- [x] Use stable system names/IDs with owner tracking in the existing scheduler while retaining native stages and access validation.
- [x] Add named system sets and set ordering to the existing scheduler without introducing a second schedule.
- [x] Add pre-initialization disable/replace operations; preserve IDs/dependencies and revalidate/recompile the schedule.
- [x] Reuse ECS, resources, events, `TypeRegistry`, and asset infrastructure for plugin features.
- [ ] Use stable serialized schema IDs and migrations; diagnose missing plugins/components and preserve unknown serialized data where the format supports it.
- [x] Add real validation plugins: Attributes, Inventory, and Navigation, using only the public API (headless sample; navigation is unobstructed Manhattan movement).
- [ ] Benchmark direct versus plugin-registered systems and composition/startup at increasing plugin/entity counts; report measurements, not unsupported guarantees.

**Gate:** gameplay systems share the engine ECS/scheduler with no per-frame plugin-registry indirection.

## Phase 4 — Renderer extensions and runtime tools UI

- [ ] **Deferred — renderer architecture gap:** expose owner-aware Prism pass/hook registration in the existing graph and actual wgpu execution path (see Phase 4 handoff below).
- [ ] Validate ordering, resource reads/writes, duplicate IDs, and graph failures before execution.
- [ ] Define GPU resource ownership/release behavior and test resize, startup failure, and device loss.
- [x] Document and demonstrate plugin-authored runtime UI using current UI APIs; do not add an editor host or generic docking system.
- [x] Include examples for animation configuration and random item spawning as ordinary plugin UI/game systems.
- [ ] Add Fog of War as a graphical validation plugin with WGSL and a real integrated pass.

**Gate:** recording-backend tests pass; GPU tests run or explicitly skip without an adapter; visual smoke is recorded. Do not add `tests/golden/` files to Git.

### Handoff — Phase 4 render graph integration (deferred)
- Implementation: [ ] incomplete
- Verification: [x] production-path audit; no implementation claimed
- Commit: pending
- Public API/behavior added: none
- Commands and results: read-only source audit of `src/renderer/prism/prism.zig`, `src/renderer/prism/core/pass_graph.zig`, `src/renderer/prism/core/extensions.zig`, `src/renderer/render_3d/gpu/gpu_3d.zig`, and `src/renderer/render_3d/gpu/pbr/renderer.zig`.
- Decisions affecting later phases: do not call the current extension callbacks from renderer frame boundaries and label them GPU passes; that would invoke CPU hooks outside the real render graph and could imply GPU work that never reaches the command recorder.
- Known limitations/blockers: `PrismService.executeGraphForView` is exercised by contract tests but is not called by production rendering. `gpu_3d.startModule` installs no-op `begin_frame`, `execute_pass`, and `end_frame` Prism callbacks. `PbrRenderer.render` records its own ordered GPU passes directly, and its transient targets/encoders are private. `RenderExtensionHook` receives only `(ctx, view_id, frame_epoch)`; `PassDesc` contains metadata but no executable recorder or backend resource bindings. Therefore no current path can insert a plugin pass into wgpu execution or validate its GPU resource lifetime.
- Next phase and entry criteria: route the production PBR pass sequence through Prism's compiled graph (or expose a renderer-owned extension contract that records into the same command stream and declares resource access), then implement owner revocation, duplicate/order/resource validation, and recording plus real-backend tests. Only after that integration should Fog of War be added as a graphical validation plugin.

## Phase 5 — Distribution, CLI, and compositional proof

- [x] Define and validate the supported `zengy.plugin.toml` subset for identity, compatibility, entrypoints, and descriptive capabilities; keep dependency resolution in Zig manifests.
- [x] Add non-destructive CLI scaffolding, deterministic local listing, metadata validation, and info commands. Scaffolding refuses an existing destination and does not edit build manifests.
- [ ] Add plugin build/test, local/Git installation, and removal workflows with explicit source-editing semantics.
- [x] Enforce one-way architecture in `tools/ci/check_architecture.py`: plugins may depend on public engine APIs; engine/product code may not import gameplay plugins.
- [x] Document that native plugins execute with process privileges and that ABI C plugins remain separate.
- [ ] Build RTS Foundation from reusable plugins (attributes, navigation, selection, formation, orders, Fog of War) and exercise movement, selection, grouping, and one system replacement.
- [ ] Build a top-down example that reuses Attributes, Inventory, and Navigation outside the RTS framework.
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
- Public API/behavior added: `examples/plugin-tools/plugin.zig` owns markup/tree construction and UI action handling through `buildRuntimeUi`; `main.zig` composes the plugin, services, and visual loop. The plugin exposes animation-rate controls and deterministic random ECS item spawning, with a plugin-owned update system advancing item phase.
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
