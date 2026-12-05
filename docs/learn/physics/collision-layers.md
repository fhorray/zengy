# Collision layers

Separate gameplay categories such as player and world.

`CollisionLayers` stores a 32-bit membership mask and a filter mask; two descriptors interact when both masks accept the opposite membership. `QueryFilter.layers` restricts queries independently. Test actual provider behavior; the Jolt wrapper has raycast but does not promise every per-collider layer scenario, and Rapier exposes fewer features. Do not use render layers as a substitute for physics layers.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/physics/components.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/components.zig)
- [src/physics/queries/queries.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/queries/queries.zig)
- [packages/physics/jolt/src/jolt_c_api.cpp](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/physics/jolt/src/jolt_c_api.cpp)
