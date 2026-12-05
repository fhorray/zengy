# `official.character`

Backend-neutral 3D character controller package for `zengy`.

## Overview

`packages/character/` provides a headless-first, deterministic character controller pipeline decoupled from any specific physics engine:

- **`src/components.zig`** — ECS components (`CharacterProfile`, `CharacterController`, `MovementIntent`, `CharacterMovementState`, `CharacterTeleportRequest`), enums (`CharacterStance`, `GroundState`, `LocomotionState`), and edge-triggered `CharacterEvent`s.
- **`src/movement.zig`** — Pure deterministic movement math (finite-vector sanitization, horizontal acceleration/braking, walk/run clamping, facing rotation, gravity/jump integration, steep-slope slide, crouch center offset, root-motion delta integration).
- **`src/grounding.zig`** — Edge-triggered transition detection (`landed`, `left_ground`, `blocked`, `stance_changed`) and moving-platform velocity compensation.
- **`src/controller_service.zig`** — `CharacterBackendVTable`, deterministic `MockCharacterBackend` for headless tests, and `CharacterService` resource managing runtime handles and events.
- **`src/backends/jolt.zig`** — Comptime-generic `JoltCharacterAdapter(JoltMod)` bridging Jolt's `CharacterExtension` to `CharacterBackendVTable` without hard-requiring Jolt at compile time.
- **`src/systems.zig` & `src/plugin.zig`** — Fixed-update ECS systems (`SetIntent`, `SetSimulate`, `SetSync`, `SetInterpolate`) and `module()` registration.

## Usage

Register `character.module()` on your `engine.App`, attach a backend to `CharacterService` (either `MockCharacterBackend` for headless simulation/tests or `JoltCharacterAdapter(@import("physics_jolt"))`), and spawn entities with `LocalTransform3D`, `CharacterController`, `MovementIntent`, and `CharacterMovementState`.
