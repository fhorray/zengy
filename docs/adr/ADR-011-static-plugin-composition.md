# ADR-011: Static Zig Plugin Composition

- **Status:** Accepted
- **Date:** 2026-12-02
- **Context:** `App.addPlugin` already adapts static Zig plugin types to `ModuleRegistry`. The plugin roadmap calls for stable identities, typed configuration, dependency composition, ownership, and runtime extension points. A second lifecycle graph would duplicate existing core behavior and conflict with the integrated architecture.

## Decision

- Static Zig plugins declare a stable `id` and a `build` hook. Optional typed configuration and lifecycle hooks remain statically checked by Zig.
- `ModuleRegistry` remains the sole lifecycle and ordering authority. Plugin APIs adapt into it; plugin-specific configuration and ownership metadata may supplement it but do not execute a second lifecycle.
- Duplicate registration is idempotent only when the stable ID and typed configuration match. Configurable plugins provide `Config.eql`; raw-memory comparison is forbidden.
- Gameplay plugins depend on public engine APIs. Core and integrated engine domains do not import gameplay plugins.
- Dynamic native plugins remain behind the existing versioned C ABI. Static Zig plugins are not translated automatically into C ABI plugins.
- Runtime panels are built by plugins with the existing UI APIs and composed by the game. This decision does not add an editor application, editor plugin API, docking system, or panel host.
- Renderer plugins extend the existing Prism graph and actual backend execution/resource lifetime rather than adding another render graph.
- Zig package dependencies remain in `build.zig.zon`; plugin metadata does not resolve dependencies independently.

## Consequences

- Public APIs must preserve deterministic startup, rollback, reverse shutdown, headless behavior, and current C ABI layout/semantics.
- Ownership tracks plugin-created registrations so they can be revoked safely; it does not imply exclusive ownership of shared ECS data or resources.
- Hot reload, marketplace, arbitrary runtime unload, a custom dependency manager, additional scripting languages, and an editor host are deferred.

## Validation

See [`../roadmap/plugin-system-implementation.md`](../roadmap/plugin-system-implementation.md) for phased gates, tests, and handoffs.
