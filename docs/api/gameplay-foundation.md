# Gameplay Foundation

Phase 4 adds CPU-only gameplay building blocks that can be exercised in headless simulations.

## States

- Transition guards can reject state changes before the `.pre_update` barrier.
- `addOnEnterSystem`, `addOnExitSystem`, and `addOnTransitionSystem` schedule lifecycle systems in `.update`.
- Child state machines can queue transitions while their parent state is inactive. `inSubState` gates systems on both parent and child.
- `inComputedState` derives a run condition from an existing resource.
- `DespawnOnEnter` and `DespawnOnExit` marker components schedule despawn through the command buffer barrier.

## Time

`ClockRegistry` owns named `Clock` domains. `App.tick` and `App.tickFixed` advance them from unscaled frame or fixed deltas and update each clock's scaled `fixed_delta_s`. Each clock has independent pause and scale settings, and clock pointers remain stable when the registry grows.

## Input replay

`InputRecording` stores canonical keyboard and mouse transitions in their original order, pointer position and motion, wheel, text, modifiers, and raw frame delta. `recordFrameWithGamepads` stores slot snapshots without capturing backend pointers. `InputPlayback.step` and `stepWithGamepads` replay a frame and return its recorded delta; playback cursors can rewind.

## Curves and spatial queries

`engine.curves` provides scalar, 2D, and 3D linear, cubic Bezier, Catmull-Rom segment and spline sampling, plus normalized easing profiles.

`engine.spatial` provides 2D/3D AABBs, oriented boxes, planes and spheres, ray intersections, sphere/AABB overlap, and a deterministic `SpatialHash2D` broad phase. The hash bounds cells per item/query, returns unique candidates sorted by caller ID, and supports in-place item updates and removals. Existing 3D BVH ray queries remain in the renderer module; no duplicate tree structure was added without workload evidence.

## Animation foundation (Phase 5 start)

`engine.animation` begins the CPU-only animation layer. `AnimationClip` owns sorted channel tracks and timeline events; `AnimationPlayer` advances once or looping playback at positive or negative speed and reports crossed events into caller-allocated storage. Track sampling clamps to clip bounds, interpolates translation and scale linearly, and uses normalized quaternion slerp for rotation. `Skeleton` validates parent-before-child ordering and computes exact local-to-global affine transforms, preserving shear produced by rotated nonuniform scales; `blendPose` combines two local TRS poses.

This initial slice deliberately has no asset import, animation graph, root motion, skinning matrices, or renderer integration. It has no dependency on SDL, GPU, or window modules.

## Completion checklist

- [x] Advanced state lifecycle, guards, substates, computed-state conditions, and state-driven despawn.
- [x] Independent virtual clock domains wired into frame and fixed ticks.
- [x] Deterministic keyboard, pointer, text, modifier, and gamepad replay.
- [x] CPU curves, splines, primitive bounds, ray queries, and 2D spatial hashing.
- [x] Initial CPU animation clips, event playback, skeleton transforms, and pose blending.
- [x] Headless tests wired into `zig build test`.
