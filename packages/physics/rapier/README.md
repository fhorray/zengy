# Rapier physics

Rapier3D is an alternative Rust-based solver. Install Rust (`cargo`, `rustc`) from [rustup.rs](https://rustup.rs) as well as matching Zig. The installer runs Cargo then Zig. Current wrapper supports rigid body creation/destruction, pose read, stepping and linear impulse. Pose setter is a no-op; velocity, forces, raycasts, sensors and events are not exposed. Do not install both Rapier and Jolt in one exclusive physics service. Match the SDK ABI version despite stale log text in the source.

See [official package documentation](../../../docs/packages/official/physics-rapier.md) and [package usage](../../../docs/packages/using-packages.md).
