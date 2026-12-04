# Agnostic Physics Roadmap (`zengy`)

This document tracks the architecture and implementation phases for `zengy`'s extensible physics subsystem.

## 1. Architecture Principles

1. **Capabilities Before Implementations:**
   - `src/physics/` (`official.physics`, `engine.physics/1`, `engine.physics.backend/2`) defines public ECS components, descriptor validation, spatial queries, collision/sensor events, and `PhysicsBackendVTable`.
   - Core physics never imports Jolt, Rapier, or any concrete solver.
2. **Declarative ECS + Authoritative Transform Integration:**
   - Entities use `scene.incremental.LocalTransform3D` (unit quaternions) alongside `RigidBody`, `Collider` / `ColliderOf`, `Velocity`, `GravityScale`, `MassProperties`, `PhysicsMaterial`, `CollisionLayers`, `Sensor`, `LockedAxes`, `ExternalForce`, `ExternalImpulse`, and `PhysicsInterpolation`.
   - `PhysicsInterpolation` writes presentation poses (`interpolated_pos` / `interpolated_rot`) from the scheduler's `fixed_alpha` without overwriting `LocalTransform3D`.
3. **Host-Controlled Ownership & Validation:**
   - Only one backend may be active at a time (`registerBackend` / `unregisterBackend` / `replaceBackend` and host-bound `cabi.attachPlugin` / `detachPlugin`), with `backend_epoch` invalidation and generational `PhysicsBodyHandle` checks.
4. **Headless-First:**
   - Without an attached backend, `src/physics/` runs deterministically with zero external C/C++ dependencies.

## 2. Fixed & Frame Pipeline

- `.fixed_update`: `physics.prepare -> physics.sync_in -> physics.before_step -> physics.step -> physics.sync_out -> physics.events -> physics.after_step`
- `.update`: `physics.interpolate`

## 3. Implementation Phases

- **Phase 1 — Physics Core Foundation (Implemented on `feat/physics`):**
  - Modular `src/physics/` architecture, descriptor validation, `cabi` v2 parity, generational handles, multi-collider `ColliderOf`, incremental change-tracked sync, multi-owner contact hooks, `tickEvents()`, `MockBackend`, and 6 JSON + visual/headless scenes in `examples/physics/`.
- **Phase 2 — Jolt Backend Expansion (`packages/physics/jolt`):**
  - `jolt_world_create_ex` honoring `PhysicsConfig`, native quaternions, `gravity_scale`, torque/angular impulses, raycast filters, `PhysicsSystem::Update()` error propagation, plus upcoming separate colliders, convex/mesh shapes, and contact listeners.
  - `packages/physics/rapier` remains experimental.
- **Phase 3 — Advanced Queries, Joints & Extensions:**
  - `shapeCast`, `overlapBox`, mechanical joints, and character controller extension SDK.
- **Phase 4 — Scripting, Prefabs & Benchmarks:**
  - Reflection/PocketPy/Lua bindings, prefab serialization, batch synchronization, and 100/1k/10k benchmarks.
