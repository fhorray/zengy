# Physics sandbox

> **Availability:** SDK / demo

Run `zig build run-visual-physics -Dzengy-profile=desktop` in a provisioned checkout. The showcase has bouncing crates, Space for impulse, R for reset and WASD camera (see source for controls). Compare against `run-physics-scenes` tests. A production Jolt sandbox needs a compatible Jolt provider and must avoid unsupported overlaps or sensors; do not conflate demo backend with installed Jolt.

## See also

- [Readme](../README.md)

## Source reference

- [examples/physics/visual.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/physics/visual.zig)
- [examples/physics/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/physics/main.zig)
