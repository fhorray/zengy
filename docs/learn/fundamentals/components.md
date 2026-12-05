# Components

Give an entity game-specific data.

```zig
const Health = struct { current: f32 = 100, maximum: f32 = 100 };
_ = try app.registerComponent(Health);
const player = try app.world.spawn();
try app.world.set(player, Health, .{});
if (app.world.get(player, Health)) |health| {
    health.current = 75;
}
```
Register types before use. Read-only operations use `getConst`; mutable access can mark changes. Remove a component with `world.remove`. Keep component data small and avoid owning pointers without an explicit lifetime plan. Health is your own component, not a built-in feature.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/core/world.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/world.zig)
- [src/core/app.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/app.zig)
