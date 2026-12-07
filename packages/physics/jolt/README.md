# Jolt physics

Jolt 5.7.0 is the recommended primary solver. It provides the current rigid body, pose, velocity, force, impulse and single-raycast integration. Install with `zengy add physics-jolt` using a matching SDK; the current source manifest has a local SDK dependency and standalone projects may need `--fork`. For a source checkout, the package has its own `build.zig` and tests. The shared library attaches to physics ABI 4, with one exclusive backend per service. Sensors, collision events, compound collider lifecycle, multi-hit rays and overlap are not exposed. Do not infer all Jolt library features from its engine integration.

See [official package documentation](https://github.com/zengyengine/website/blob/refac/documentation-migration/content/docs/packages/official/physics-jolt.md) and [package usage](https://github.com/zengyengine/website/blob/refac/documentation-migration/content/docs/packages/using-packages.md).
