# Physics interpolation

Smooth visual movement between fixed ticks.

`PhysicsInterpolation` keeps previous/current poses and an interpolated presentation pose. Use fixed simulation transforms for gameplay and queries; use presentation transforms for rendering. Do not feed interpolated values back to the solver. `SetInterpolate` updates presentation after simulation; teleportation or provider changes require history reset. Validate render consumer behavior when using mixed transform components.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/physics/components.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/components.zig)
- [src/physics/systems/sync.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/systems/sync.zig)
- [src/scene/incremental.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/incremental.zig)
