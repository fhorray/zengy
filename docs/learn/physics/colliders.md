# Colliders

Describe the shape of an entity for physics.

Available primitive shapes are box (half-extents), sphere (radius) and capsule (radius and half-height). `Collider` has local translation and quaternion rotation. Supply positive finite dimensions. Visual mesh and collider are independent: a mesh alone does not collide. `ColliderOf` attaches a collider entity to a body for multi-collider setups, but neither official backend implements separate collider lifecycle in this revision. Complex mesh/heightfield and convex hull shapes are not in the core union.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/physics/components.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/components.zig)
- [src/physics/backend/interface.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/backend/interface.zig)
