# Character controller (`official.character`)

> **Availability:** Repository SDK module (`character`) with optional Jolt `CharacterVirtual` backend adapter

Provides a backend-neutral 3D character controller package (`packages/character`) with deterministic movement integration, crouch ceiling clearance, moving platform velocity compensation, edge-triggered grounding events, smooth facing, fixed-alpha visual interpolation, and a `CharacterBackendVTable` contract.

## Integration modes

- **Headless / custom backend**: Bind any implementation of `character.CharacterBackendVTable` (including `character.MockCharacterBackend` for deterministic tests) via `CharacterService.setBackend`.
- **Jolt Physics**: Instantiate `character.JoltCharacterAdapter(physics_jolt)` over `physics_jolt.CharacterExtension` (`zengy.physics.jolt.character` v1).

## See also

- [Package README](../../../packages/character/README.md)
- [Jolt physics](physics-jolt.md)
- [Animation](../../reference/animation.md)
