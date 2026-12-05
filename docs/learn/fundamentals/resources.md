# Resources

Share game-wide settings rather than duplicating them on every entity.

```zig
const Settings = struct { difficulty: f32 = 1.0 };
try app.resources.insert(Settings, .{ .difficulty = 1.5 });
```
In a system, `ctx.resources.get(Settings)` returns an optional mutable pointer. Use `getConst` for reading. Define who owns cleanup of resource data; a plugin's ownership of registrations is not ownership of every resource or entity. Use resources for settings, queues and caches, components for per-entity data.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/core/resources.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/resources.zig)
