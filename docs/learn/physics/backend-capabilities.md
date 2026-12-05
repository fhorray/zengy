# Backend capabilities

Select features by what the provider actually implements.

| Operation | Jolt | Rapier |
| --- | --- | --- |
| Rigid body create/destroy/step | Yes | Yes (limited) |
| Pose read | Yes | Yes |
| Pose write | Yes | No-op |
| Velocity read/write, force | Yes | No |
| Impulse | Yes | Linear only in wrapper |
| Single raycast | Yes | No |
| Raycast all / overlap sphere | No | No |
| Sensors / collision events | No | No |
| Separate colliders / contact hooks | No | No |
| Shape cast / joints / character / vehicles / soft bodies | Not exposed | Not exposed |

`getCapabilities()` returns advertised flags; `supportsSeparateColliders()` checks the independent collider contract. Some optional callbacks are not represented by flags. `raycast` flag is not a guarantee of multi-hit support; inspect the operation and handle explicit errors. CCD and sleeping flags are not advertised by the official wrappers. The reference backend is for tests and demos, not equivalent to a production solver.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [packages/physics/jolt/src/physics_jolt.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/physics/jolt/src/physics_jolt.zig)
- [packages/physics/rapier/src/physics_rapier.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/physics/rapier/src/physics_rapier.zig)
- [src/physics/capabilities.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/capabilities.zig)
