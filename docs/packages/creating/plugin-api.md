# Plugin API

Register your package behavior in a game.

```zig
const zengy = @import("zengy");
const Health = struct { value: f32 = 100 };
pub const HealthPlugin = struct {
    pub const id = "community.health";
    pub fn build(app: *zengy.App) !void {
        _ = try app.registerComponent(Health);
    }
};
```

A consumer calls `try app.addPlugin(HealthPlugin)` before initialization. Optional `start`, `rollback`, `stop` hooks integrate with the existing lifecycle. Use a stable unique ID. `app.addSystem` inherits the active owner; cleanup for custom data must be explicit. There is no generic static runtime unload/hot reload.

## See also

- [Readme](README.md)
- [Using Packages](../using-packages.md)

## Source reference

- [src/core/app.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/app.zig)
- [src/core/module_registry.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/module_registry.zig)
