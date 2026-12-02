# ADR-008: Application and Package Boundaries

> **Status note (2026-12-02):** This ADR records the original application/package boundary decision. The `apps/editor` application and app-local shell were later removed from the active repository scope; only the manifest-driven runtime currently remains under `apps/`.

- **Status:** Accepted
- **Date:** 2026-11-25

## Context
`packages/` had grown to hold more than reusable capabilities. The manifest-driven runtime lived under `tools/runtime`, the editor shell (panel registry, undo/redo policy) was an installable package, and `remote` imported `editor_shell` directly, so a generic inspection package knew about one application's state.

## Decision
Ownership is decided by layer:

| Layer | Location | Owns |
|---|---|---|
| Engine SDK | `src/engine.zig`, `src/core/` | Minimal headless infrastructure. |
| Packages | `packages/` | Optional, reusable capabilities and providers with application-independent semantics. |
| Applications | `apps/` | Product-specific composition, lifecycle, policies and workflows (currently `apps/runtime`). |
| Tools | `tools/` | Developer automation (`cli`, `ci`). |
| Examples / projects / tests | `examples/`, `projects/`, `tests/` | Demonstrations, integration sandboxes and fixtures. |

Dependency direction: core imports nothing above it; packages may import core and other packages (acyclic) but never applications, tools, examples or tests; applications may import core and packages; tools may import core and packages. Launching an executable (the CLI starting `zengy-runtime`) is not a source dependency. `tools/ci/check_architecture.py` enforces these rules.

Concrete changes:
- `tools/runtime` moved to `apps/runtime/src`; the `zengy-runtime` binary name and launch contract are unchanged.
- `packages/editor-shell` moved to `apps/editor` (`src/shell.zig`). It is an application-local build module, no longer a public SDK module or CLI package. Module ID `app.editor.shell` and capability `editor.shell/1` use the application namespace instead of `official.*`/`engine.*`.
- `remote` defines a small optional `RemoteIntegration` (edit hook and panel visitor). `apps/editor/src/remote_adapter.zig` implements it on top of the shell; compositions call `remote_adapter.attach(&app)` after `app.initialize()`.

- `visual-inspector` moved to `apps/editor/examples` because it composes the editor shell and adapter.
- `build.zig` was split into `build/modules.zig`, `examples.zig`, `tools.zig`, `apps.zig` and `tests.zig`; the target and step names are unchanged.
- The CLI source was split into `catalog.zig`, `process.zig`, `project.zig` and `install.zig`; `ui-widgets` and `ui-plume` are now installable catalog entries.

## Breaking changes
- `editor-shell` is no longer a package: removed from `zengy add`, from the public Zig modules and from `packages/`.
- Editor shell identifiers changed: module `official.tools.editor_shell` is now `app.editor.shell`; capability `engine.tools.editor_shell/1` is now `editor.shell/1`.
- Remote edits enter undo history only after `remote_adapter.attach(&app)`.
- `packages/sdl3` moved to `third_party/sdl3`. A `zengy` CLI from before this change installs `packages/sdl3` from the `main` archive and will not find it once `main` has the new layout; update the CLI. `zengy add` takes `--ref=<branch>` (or `ZENGY_REF`) to choose the archive and `--fork=<checkout>` to install from a local checkout.
- `tools/runtime` is now `apps/runtime/src`; the `zengy-runtime` binary is unchanged.

## Source archive policy
`build.zig.zon` `.paths` ships the SDK and its applications: `build`, `include`, `src`, `packages`, `third_party`, `apps`. `examples/`, `tools/`, `benchmarks/`, `tests/` and `projects/` are development-only and are not in the archive, so steps that need them (`run-*`, `cli`, `run-bench`, golden image checks) work only in a full checkout; declaring them is harmless because the build graph is lazy. The architecture guard fails if a shipped module root lives in a directory missing from `.paths`.

## Alternatives considered
- Keep all tooling as packages: leaves reverse dependencies and ships product policy as public API.
- Move reusable tooling (remote, gizmos, testing, file watching) into apps: these are application-independent capabilities and stay packages.
- Regroup `packages/` into new categories: churn that breaks public names and paths for no boundary benefit.

## Consequences
- `editor-shell` is not a public module or CLI package. No compatibility layer, deprecation period or migration path is provided.
- Remote edits enter undo history only when the application attaches the adapter. Without one, `set_component_field` writes directly and `list_panels` returns `{"panels":[]}`.
- An adapter error is returned to the caller; Remote never retries it as a direct write.

## Exceptions
Vendored SDL3 SDK files and their provisioning manifest live in `third_party/sdl3` (moved from `packages/sdl3`), since they are infrastructure, not a feature package. The build, CLI installer and `.paths` use the new location.

## Out of scope
Scene documents, editor selection, document history, panels and editor executables are application-owned concerns if an editor application is reintroduced. This ADR does not create or retain them.
