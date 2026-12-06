# Navigation

> **Availability:** Optional statically linked package under packages/navigation

navigation_recast implements the backend-neutral zengy.navigation contract with the pinned
[zrecast](https://github.com/pedronaugusto/zrecast) Recast/Detour provider. The package cooks
right-handed, Y-up geometry in meters into checksummed, fingerprinted navigation assets and
provides point projection, bounded path queries, dynamic obstacle overlays, off-mesh link markers,
bounded debug geometry, and a fixed-update character-agent system. A real Jolt CharacterVirtual
consumer fixture verifies obstacle detours against a static physics wall.

The package depends on the integrated SDK plus the optional character module. It is statically
linked into Zig applications through a package dependency; it is not a shared library for zengy
add. See the [package README](../../../packages/navigation/README.md) for bake settings,
coordinate rules, usage, obstacle behavior, and build commands.

## See also

- [Navigation API](../../reference/navigation.md)
- [Character controller](character.md)
