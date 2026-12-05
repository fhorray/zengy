# Components

**Namespace:** `zengy.core.world`

Register with `app.registerComponent(T)` or `world.registerComponent(T)`. Dynamic raw storage has descriptor and alignment contracts (maximum component alignment 64). `enableChangeTracking(T)`, `markChanged`, `removedSince` support incremental systems. Component hooks cover add/insert/replace/remove/despawn. Do not use raw setters to bypass required lifecycle or retain pointers across structural mutation.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/world.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/world.zig)
