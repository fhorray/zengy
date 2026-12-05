# Rapier physics

> **Availability:** Native optional provider

Rapier3D is an alternative Rust-based solver. Install Rust (`cargo`, `rustc`) from [rustup.rs](https://rustup.rs) as well as matching Zig. The installer runs Cargo then Zig. Current wrapper supports rigid body creation/destruction, pose read, stepping and linear impulse. Pose setter is a no-op; velocity, forces, raycasts, sensors and events are not exposed. Do not install both Rapier and Jolt in one exclusive physics service. Match the SDK ABI version despite stale log text in the source.

## See also

- [Using Packages](../using-packages.md)
- [Backend Capabilities](../../learn/physics/backend-capabilities.md)

## Source reference

- [packages/physics/rapier/src/physics_rapier.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/physics/rapier/src/physics_rapier.zig)
- [packages/physics/rapier/src/plugin_entry.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/physics/rapier/src/plugin_entry.zig)
- [packages/physics/rapier/build.zig.zon](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/physics/rapier/build.zig.zon)
