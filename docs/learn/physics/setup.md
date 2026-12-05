# Enable physics

Install and verify a compatible solver before using physics.

The SDK includes `zengy.physics`. Without an attached solver, it does not simulate rigid bodies. The CLI catalog recognizes `physics-jolt` and `physics-rapier`.

```sh
zengy list-official
zengy add physics-jolt
zengy run --headless --ticks 60
```
The add command is implemented but a clean-project install may fail because the package references the SDK via a relative path. A matching local checkout with `--fork` is the current development workaround; see CLI add for prerequisites. The headless runtime reports `physics_backend` and `physics_steps`. Installing a solver does not expose physics operations to Python automatically. For Zig apps, register the chosen backend through its documented module or native host. Do not load both exclusive solvers.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/physics/physics.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/physics.zig)
- [tools/cli/install.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/install.zig)
- [packages/physics/jolt/build.zig.zon](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/physics/jolt/build.zig.zon)
