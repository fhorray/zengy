# ADR-010: Breaking Engine Consolidation

- **Status:** Accepted
- **Date:** 2026-12-02
- **Related:** ADR-001, ADR-002, ADR-003, ADR-008-application-package-boundaries.md, ADR-009-integrated-sdk-profiles.md

## Context

The unified SDK facade still exposed dozens of subsystem modules and stored nearly all engine
implementations under `packages/`. That arrangement preserved the previous package architecture
and made internal systems look like separately installed extensions.

## Decision

- Move fundamental engine systems into domain directories under `src/`; preserve functionality,
  lifecycle order, serialized identifiers, and plugin ABI behavior.
- Keep `packages/` for the independently removable integrations Jolt, Rapier, Lua, Python,
  UI Markup, and Remote. Enforce this allowlist with the architecture checker.
- Make `@import("zengy")` the canonical SDK. Group public subsystems under domain namespaces and
  remove the former flat package-shaped namespaces without compatibility wrappers.
- Expose only `zengy`, `engine`, and `zengy_testing` as public Zig modules. Use `createModule`
  for internal subsystem wiring.
- Keep dynamic service resolution for external and binary providers. Built-in code should use
  typed resources where it already owns a typed resource, and subsystem registration belongs to
  bootstrap composition.
- Keep application binaries under `apps/`; keep CLI and integration sandboxes under
  `tests/projects/`. There is no separate repository-level `projects/` layer.
- Since the engine remains pre-1.0, record the source-breaking consolidation as version `0.3.0`.

## Consequences

- First-party consumers and fixtures use the canonical SDK names and integrated source paths.
- Headless composition stays independent of native graphics providers.
- CI fails if fundamental implementation directories return under `packages/`, if a source root
  is missing, or if public build module classifications drift.
- ADR-009's compatibility promises for flat module names and CLI aliases are superseded.
