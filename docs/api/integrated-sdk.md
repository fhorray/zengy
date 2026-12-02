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

Use `App.addPlugin` for statically known Zig plugins. Each plugin declares a stable `id`
and a required `build(app) !void` function. A configurable plugin declares `Config`,
implements `Config.eql(a, b) bool`, and accepts the configuration in `build(app, config)`:

```zig
const GamePlugin = struct {
    pub const id = "game.health";
    pub const Config = struct {
        starting_health: f32 = 100,

        pub fn eql(a: @This(), b: @This()) bool {
            return a.starting_health == b.starting_health;
        }
    };

    pub fn build(app: *zengy.core.App, config: Config) !void {
        try app.registerComponent(Health);
        try app.resources.insert(HealthSettings, .{ .starting_health = config.starting_health });
        try app.addSystem(.{ .name = "game.health", .stage = .update, .run = updateHealth });
    }
};

try app.addPluginWithConfig(GamePlugin, .{ .starting_health = 150 });
```

Plugins use the engine's normal module lifecycle order and must be registered before
`initialize`. Re-registering the same stable ID and equal configuration is idempotent;
different configurations return `error.PluginConfigurationConflict`. Plugins without a
`Config` can use `app.addPlugin(GamePlugin)`. Declare typed dependencies with
`pub const dependencies = .{ OtherPlugin };`; they join the module capability graph.
Systems registered from `build` inherit the plugin owner ID and are removed on rollback or
shutdown. Use `app.currentPluginOwnerId()` with owner-aware event APIs. `app.registerPluginSchema`
and `app.registerPluginMigration` assign reflection schemas/migrations to the building plugin;
`assets.registerPluginImporter` also registers importer cleanup automatically. Other optional
subsystems can attach teardown work with `app.registerPluginCleanup(context, callback)`;
Prism plugins can use `zengy.renderer.prism.registerPluginHook(app, descriptor)` for owner-aware
PBR command-recording hooks with declared resource access.
`app.disableSystem` skips execution while preserving the ordering node; `app.removeSystem` removes
the node and lets schedule validation report broken references. `app.replaceSystemCallback` keeps
metadata, and `app.replaceSystem` replaces the full descriptor. Typed scheduler access keys are
available through `engine.access.components(.{ T })` and `engine.access.resources(.{ T })`.
Use those canonical type-derived keys for scheduler conflict hints. Manual strings remain useful
for advanced or external contracts, but they must exactly match the corresponding canonical key
(`component:<fully-qualified-type>` or `resource:<fully-qualified-type>`) to describe a conflict.
Disabled systems and systems whose `run_if` condition is false advance their change/removal cursor
at each skipped stage; when re-enabled, they do not replay changes from the skipped interval.
Parallel event buffers retain up to the EventBus capacity per system, preserving serial overflow
order at merge. If the batch's maximum inline event storage exceeds
`AppConfig.parallel_event_buffer_budget_bytes`, the scheduler runs that batch serially. Heap
allocations for dynamically sized event payloads are outside this inline-storage budget.
C ABI extensions continue to use the versioned plugin host independently.
See [ADR-011](../adr/ADR-011-static-plugin-composition.md) and the
[plugin guide](../guides/plugins.md) for examples and lifecycle details, and the
[implementation roadmap](../roadmap/plugin-system-implementation.md) for implementation status.
