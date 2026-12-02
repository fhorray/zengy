# ADR-003: Capability and Provider Resolution

- **Status:** Accepted
- **Date:** 2026-11-23

> **Status note (2026-12-02):** Partially superseded by [ADR-009](ADR-009-integrated-sdk-profiles.md) for the default application composition: supported profiles now select standard module sets through a bootstrap. Service IDs, provider exclusivity, version checks, and resolution errors remain active for module initialization and custom compositions.

## Decision
- Services are identified by semantic capability IDs with major version suffix (e.g., `engine.log/1`, `engine.graphics.device/1`).
- `ServiceRegistry` enforces explicit exclusivity policies (`exclusive: bool`).
- If multiple providers register an exclusive capability without explicit selection, resolution fails deterministically with `AmbiguousProvider`.
- Missing required capabilities fail with `ProviderNotFound`; incompatible majors fail with `VersionMismatch`.
- Cyclic dependencies fail with `DependencyCycle`.
