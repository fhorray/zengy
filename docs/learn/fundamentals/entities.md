# Entities

Represent a player or item with an entity handle.

An entity is an identity, not a class. Attach data using components. Handles are generational; validate them before using references stored across frames.

```zig
const player = try app.world.spawn();
if (app.world.isAlive(player)) {
    _ = app.world.getGuid(player);
}
_ = try app.world.despawn(player);
```

Use deferred commands when a running query would otherwise be structurally modified. Do not serialize a raw live handle as a permanent object ID; use stable identity and remap references.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/core/world.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/world.zig)
