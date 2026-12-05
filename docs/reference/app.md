# Application

**Namespace:** `zengy.App`, `zengy.AppConfig`

`init(allocator, config) App`, `deinit()`, `registerComponent(T) !ComponentTypeId`, `addSystem(desc) !void`, `registerModule(module) !void`, `initialize() !void`, `tick(frame_dt: f64) !void`, `tickFixed() !void`, `run() !void`, `runRealtime(io) !void`, `quit()`, `shutdown()`. Configure `fixed_dt`, `max_frames` and parallel scheduling as required. Register modules and systems before initialization, stop at a safe boundary, and always deinitialize. Startup failure must be handled.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/app.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/app.zig)
