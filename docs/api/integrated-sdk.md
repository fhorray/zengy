# Integrated SDK

`@import("zengy")` is the public game development entrypoint. Subsystems are grouped under canonical domains such as `zengy.renderer`, `zengy.platform`, `zengy.scene`, `zengy.ui`, and `zengy.scripting`. The old flat package-shaped namespaces were removed. `@import("engine")` remains the lower-level API for custom engine composition.

The build exposes only `zengy`, `engine`, and `zengy_testing` as public Zig modules. Built-in subsystem modules are private build details composed by the SDK. `zengy add` is reserved for independent optional integrations; core features are available through the SDK and bootstrap.

For manifest-driven `game.toml` projects, the runtime profile selects built-in engine features. The `plugins` field accepts separately built native shared-library paths; it does not accept SDK namespace names.

## Profiles

Build with `-Dzengy-profile=headless` (the default) or `-Dzengy-profile=desktop`. A headless build rejects a desktop startup request with `error.DesktopProfileNotEnabled` before registering modules. A desktop build can run either profile.

```zig
const zengy = @import("zengy");

var app = zengy.core.App.init(allocator, .{});
defer app.deinit();
try zengy.bootstrap.registerModules(&app, .{ .profile = .headless });
```

The headless profile registers built-in assets, scene, prefab, physics, and backend-neutral platform capabilities without initializing SDL3 or wgpu. Physics runs in no-op mode until an optional provider is selected. The desktop profile composes SDL3, wgpu, and the renderer through bootstrap configuration.

```zig
try zengy.bootstrap.registerModules(&app, .{
    .profile = .desktop,
    .renderer = .{ .ui = true, .helios = false, .editor_tools = false },
});
```

The renderer composition owns the wgpu provider, shared 2D and 3D renderers, and Prism registration. UI widgets, Plume, Helios, and editor tools are selected through the same bootstrap configuration; no subsystem creates a second graphics device.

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
    pub fn build(app: *zengy.core.App) !void {
        try app.registerComponent(Health);
        try app.addSystem(.{ .name = "game.health", .stage = .update, .run = updateHealth });
    }
};

try app.addPlugin(GamePlugin);
```

Plugins use the engine's normal module lifecycle order. Register them before `initialize`;
registering the same type twice returns `error.DuplicateModule`. C ABI extensions continue to
use the versioned plugin host.
