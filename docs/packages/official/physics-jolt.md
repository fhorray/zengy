# Jolt physics

> **Availability:** Native optional provider

Jolt 5.7.0 is the recommended primary solver. It provides the current rigid body, pose, velocity, force, impulse and single-raycast integration. Install with `zengy add physics-jolt` using a matching SDK; the current source manifest has a local SDK dependency and standalone projects may need `--fork`. For a source checkout, the package has its own `build.zig` and tests. The shared library attaches to physics ABI 4, with one exclusive backend per service. Sensors, collision events, compound collider lifecycle, multi-hit rays and overlap are not exposed. Do not infer all Jolt library features from its engine integration.

## See also

- [Using Packages](../using-packages.md)
- [Backend Capabilities](../../learn/physics/backend-capabilities.md)

## Source reference

- [packages/physics/jolt/build.zig.zon](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/physics/jolt/build.zig.zon)
- [packages/physics/jolt/src/physics_jolt.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/physics/jolt/src/physics_jolt.zig)
- [packages/physics/jolt/src/plugin_entry.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/physics/jolt/src/plugin_entry.zig)
