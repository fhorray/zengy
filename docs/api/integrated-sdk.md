# Integrated SDK

The public `zengy` module is a facade over the existing SDK modules. It re-exports their namespaces and keeps `engine.App`, `engine.World`, and other core types as the canonical definitions. Existing `@import("engine")` projects remain supported. The headless profile omits native SDL3/wgpu provider namespaces so its SDK build stays independent of those system SDKs; the desktop profile exposes them.

## Profiles

Build with `-Dzengy-profile=headless` (the default) or `-Dzengy-profile=desktop`. A headless build rejects a desktop startup request with `error.DesktopProfileNotEnabled` before registering modules. A desktop build can run either profile.

```zig
const zengy = @import("zengy");

var app = zengy.App.init(allocator, .{});
defer app.deinit();
try zengy.bootstrap.registerModules(&app, .{ .profile = .headless });
```

The headless profile registers the existing default module bundle and does not initialize SDL3 or wgpu. The desktop profile registers the SDL3/wgpu, 2D draw, 3D GPU, camera, and 3D render modules used by the visual 3D example. Keep individual modules available for specialized compositions and tests.

Run the visual pilot with:

```sh
zig build run-visual-3d -Dzengy-profile=desktop
```

## Zig plugins

Use `App.addPlugin` for statically known Zig plugins. Each plugin type has a required
`build(app) !void` function and may define `start(app) !void`, `stop(app) void`, and
`rollback(app) void` lifecycle hooks:

```zig
const GamePlugin = struct {
    pub fn build(app: *zengy.App) !void {
        try app.registerComponent(Health);
        try app.addSystem(.{ .name = "game.health", .stage = .update, .run = updateHealth });
    }
};

try app.addPlugin(GamePlugin);
```

Plugins are identified by their Zig type name and use the normal module lifecycle order.
Register them before `initialize`; registering the same type twice returns
`error.DuplicateModule`. `rollback` is called if `build` fails after committing app state.
`stop` is called after a successful build during startup rollback or shutdown. C ABI
extensions continue to use the versioned plugin host.
