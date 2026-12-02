# Integrated SDK

The public `zengy` module is a facade over the existing SDK modules. It re-exports their namespaces and keeps `engine.App`, `engine.World`, and other core types as the canonical definitions. Existing `@import("engine")` projects remain supported. The headless profile omits native SDL3/wgpu provider namespaces so its SDK build stays independent of those system SDKs; the desktop profile exposes them.

Use the SDK dependency and supported bootstrap profiles instead of installing core namespaces one at a time. `zengy add camera`, `zengy add input`, `zengy add scene`, and other legacy core names now print their `zengy.*` namespace and do not copy duplicate package sources. The official CLI package list is reserved for independent native plugins such as `physics-jolt` and `physics-rapier`.

For manifest-driven `game.toml` projects, the runtime profile selects the integrated SDK
features. The `plugins` field is for separately built native shared-library paths; it does
not accept SDK namespace names such as `scene` or `physics`.

## Profiles

Build with `-Dzengy-profile=headless` (the default) or `-Dzengy-profile=desktop`. A headless build rejects a desktop startup request with `error.DesktopProfileNotEnabled` before registering modules. A desktop build can run either profile.

```zig
const zengy = @import("zengy");

var app = zengy.App.init(allocator, .{});
defer app.deinit();
try zengy.bootstrap.registerModules(&app, .{ .profile = .headless });
```

The headless profile registers the default module bundle, including assets, scene, prefab, and the backend-neutral physics contract; it does not initialize SDL3 or wgpu. Physics runs in no-op mode until an optional backend is selected. The desktop profile registers SDL3 keyboard/mouse and gamepad input, haptics, wgpu, the same backend-neutral simulation and asset modules, 2D draw, 3D GPU, and 3D rendering. Keep individual modules available for specialized compositions and tests.

Desktop applications can select the integrated renderer and optional frontends through the bootstrap configuration:

```zig
try zengy.bootstrap.registerModules(&app, .{
    .profile = .desktop,
    .renderer = .{ .ui = true, .helios = false, .editor_tools = false },
});
```

The renderer composition owns the wgpu provider, shared 2D and 3D renderers, and Prism registration. UI widgets/Plume, Helios, and editor tools are selected in the same config; none creates a second graphics device. `ui_core` remains part of the backend-neutral simulation bundle.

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
