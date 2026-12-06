# Navigation API

The SDK exposes the backend-neutral contract at zengy.navigation. Providers implement its
NavigationVTable; the Recast/Detour implementation and character agents live in the optional
navigation_recast package.

## Contract

- NavigationService.loadMesh checks the cooked asset envelope and backend identity. Providers
  must retain or copy the payload before returning; unloadMesh releases provider-owned state.
- projectPoint requires finite positions and positive extents.
- findPath requires a non-empty caller-owned waypoint buffer and a non-zero node bound.
  Results distinguish complete, partial, and unreachable_path. The provider may write only
  inside that buffer.
- meshRevision changes when runtime navigation data changes; agents compare revisions before
  reusing paths.
- Dynamic obstacle operations are optional vtable entries. Unsupported providers return
  UnsupportedNavigationCapability.
- Providers may optionally implement bounded navmesh-edge extraction for diagnostic views. The
  caller owns the output buffer, and a truncated result reports `complete = false`.
- Cooked ZENGYNAV assets have a strict versioned envelope; unrecognized versions are rejected.

The asset records the agent profile the mesh was cooked for. A provider should reject queries
using a different profile instead of silently applying the wrong clearance. Coordinates and units
are declared by each backend; navigation_recast uses right-handed Y-up meters.

## Character agents

The optional package registers NavigationAgent and a fixed-update steering system. It writes
only character.MovementIntent at AI authority. The character controller and physics provider
remain responsible for collision and actual movement. Goals and schedules are game-owned.
Path-query budgets, cached waypoints, arrival detection, stuck refresh, and neighboring-agent
separation are part of the package system. Off-mesh points pause movement and expose an authored
user id so game code can perform and complete the action.

The Recast package applies cylinder and box obstacle updates as a query overlay and increments the
mesh revision. Applications must update that overlay together with their physics collider; the
navigation API does not create physics bodies. Its debug helpers queue mesh edges, paths, waypoint
actions, agent clearance, goal, and state through the existing gizmo service. Debug extraction is
explicit and uses caller-owned scratch space, so it does not run during ordinary path following.

The package's deterministic headless tests cover cooking, query bounds, area/profile validation,
obstacle detours and blocking. `tests/projects/navigation-jolt` is an external consumer test that
uses Jolt CharacterVirtual to follow a route around a static physical wall.

See [official Navigation package](../packages/official/navigation.md) and
[Character controller](../packages/official/character.md).
