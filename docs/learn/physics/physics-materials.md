# Physics materials

Tune friction and bounce independently of visual materials.

`PhysicsMaterial` contains `friction` (default 0.5) and `restitution` (default 0). Attach it to a collider/body with a supported provider. Test a falling ball and sliding box to compare restitution and friction. Physics material is not PBR material. Runtime property changes and compound collider overrides require backend support; do not assume every descriptor field is implemented identically.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/physics/components.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/components.zig)
- [packages/physics/jolt/src/physics_jolt.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/physics/jolt/src/physics_jolt.zig)
