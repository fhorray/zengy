# ADR-009: Integrated SDK Facade and Application Profiles

- **Status:** Accepted
- **Date:** 2026-12-02
- **Related:** ADR-001, ADR-002, ADR-003, ADR-008-application-package-boundaries.md

> **Superseded in part:** ADR-010 removes the former flat subsystem namespaces, public subsystem
> build modules, and legacy CLI feature aliases under the authorized breaking consolidation.

## Context

The engine had a stable minimal core and many separately wired SDK modules, but new
applications had to discover and register a long list of modules themselves. The
manifest-driven runtime and visual examples also composed overlapping module sets. This
made the public entrypoint and the dependency requirements of a headless application hard
to communicate consistently.

## Decision

- `@import("zengy")` is the recommended entrypoint for new Zig applications. It re-exports
  the public SDK namespaces and preserves the canonical core type identities from
  `@import("engine")`.
- `zengy.bootstrap.registerModules` supplies the standard `headless` and `desktop`
  compositions. The headless profile contains no SDL3 or wgpu provider imports or runtime
  linkage. Desktop compositions select SDL3, wgpu, the shared render stack, and optional
  frontends through bootstrap configuration.
- Individual modules remain public and composable for custom applications, tests, and
  third-party providers. The CLI catalog is for independent native plugin packages, not
  for SDK namespaces already included by the SDK dependency.
- Existing `@import("engine")` consumers and documented CLI aliases remain supported.
  Compatibility names are removed only through an explicit API/versioning decision.

## Consequences

- The minimal core remains headless and dependency-light; the integrated facade is the
  standard application-facing entrypoint above it.
- Headless runtime builds use a separate entrypoint so source imports and link dependencies
  cannot accidentally pull in desktop providers.
- The desktop SDK requires the pinned wgpu-native SDK and SDL3 for native visual builds.
- Documentation and build checks must distinguish SDK namespaces, installable native
  plugins, and low-level custom module composition.
- Phase 6 review found no unreferenced public wrapper safe to remove. `syncInputSystem` is
  retained because it is documented as a source-compatibility API; the legacy `engine`
  facade and bootstrap modules have active consumers.
