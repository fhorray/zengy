# Character movement

Build a small character motor with available primitives.

Start with a capsule, locked rotation, a fixed-update velocity or impulse policy, and a downward raycast on a provider that supports it. Separate movement intent from physical state. A single ray is not a swept capsule: it cannot robustly resolve ledges, stairs, penetration or sliding. A production character controller needs additional query/controller capabilities or a specialized provider. No built-in `CharacterController` API is available.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/physics/components.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/components.zig)
- [src/physics/backend/interface.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/backend/interface.zig)
