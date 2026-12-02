# Building Zengy Plugins

Zengy supports two separate extension paths: statically composed Zig plugins and the
versioned native C ABI. This guide covers statically composed Zig plugins. See the
[integrated SDK API](../api/integrated-sdk.md) for the current module imports and the
[implementation roadmap](../roadmap/plugin-system-implementation.md) for scope and status.

## Define and register a plugin

A Zig plugin is a compile-time type with a stable, globally unique `id` and a `build`
function. It uses the same `App`, ECS, scheduler, resources, events, services, and lifecycle
as the rest of the game.

```zig
const engine = @import("engine");

pub const HealthPlugin = struct {
    pub const id = "game.health";

    pub fn build(app: *engine.App) !void {
        _ = try app.registerComponent(Health);
        try app.addSystem(.{
            .name = "game.health.regenerate",
            .stage = .update,
            .run = regenerate,
        });
    }
};
```

Compose it before initialization:

```zig
try app.addPlugin(HealthPlugin);
try app.initialize();
```

The public static Zig plugin API is available to an application that imports the engine SDK.
The executable example at `examples/plugin-tools/` demonstrates settings, plugin systems,
and runtime UI built with the existing UI APIs.

## Configuration and composition

A configurable plugin declares a typed `Config`, defines `Config.eql(a, b) bool`, and accepts
the value as the second argument to `build`. The app stores that value for deferred lifecycle
callbacks. Adding the same plugin with an equal configuration is idempotent; a different
configuration under the same ID returns `error.PluginConfigurationConflict`.

```zig
pub const Config = struct {
    max_health: f32 = 100,

    pub fn eql(a: Config, b: Config) bool {
        return a.max_health == b.max_health;
    }
};

pub fn build(app: *engine.App, config: Config) !void {
    try app.resources.insert(HealthSettings, .{ .max_health = config.max_health });
}

try app.addPluginWithConfig(HealthPlugin, .{ .max_health = 150 });
```

Declare dependencies as plugin types in `pub const dependencies = .{ OtherPlugin };`. The
app composes those types automatically and uses ModuleRegistry's capability graph for ordered
startup and reverse shutdown. `app.ensurePlugin(Plugin)` preserves a configuration already
chosen by the app or another framework. Frameworks are ordinary plugins that compose other
plugins; they do not create a second lifecycle manager.

## Lifecycle, ownership, and replacement

Optional `start(app) !void`, `rollback(app) void`, and `stop(app) void` hooks follow the
existing Module lifecycle. A plugin's stable owner ID is active while its `build`, `start`,
`rollback`, or `stop` hook runs. Systems added through `app.addSystem` inherit that owner and
are removed automatically when the plugin rolls back or stops. Event subscriptions and
reflection schemas/migrations can use `app.currentPluginOwnerId()` with their owner-aware APIs.

An optional subsystem can attach teardown work with
`app.registerPluginCleanup(context, callback)`. The callback receives its context and owner ID
when the plugin rolls back or stops. Its context must remain valid through the plugin's
`stop` callback. Asset importers can use `assets.registerPluginImporter(app, descriptor)` to
associate and remove importers automatically.

Before `initialize`, `app.disableSystem(name)` removes a system and `app.replaceSystem(desc)`
replaces one while preserving its stable name and ordering edges. The scheduler continues to
validate system access declarations and stage ordering.

Ownership applies to registrations. It does not mean a plugin exclusively owns shared
components, entities, or resources. Plugins should remove only the data they are responsible
for and should define explicit persistence/migration behavior for serialized data.

## Runtime tools and UI

Plugins can register systems that build or update UI through Zengy's existing retained UI,
widget, and Plume APIs. The game decides which UI to compose. There is no editor extension host,
generic docking system, or engine-owned plugin panel registry. See `examples/plugin-tools/` for
a game-owned runtime tools screen and deterministic item spawning.

## Distribution and trust

`zengy.plugin.toml` is descriptive metadata. The CLI currently supports manifest inspection
and validation; Zig's `build.zig.zon` remains the dependency source of truth. A manifest does
not install, sandbox, compile, or load Zig source. Zig plugins are linked into the application
by the project build.

Native C ABI plugins remain a separate extension path and must obey the versioned contract in
[`engine_extension.h`](../../include/engine_extension.h). Native plugins run with the process
privileges of the host application; only load code the application trusts. They do not acquire
the lifecycle or safety properties of statically composed Zig plugins.

## Current limits

The plugin system does not provide a marketplace, custom dependency solver, arbitrary runtime
unload, hot reload, or scripting-language plugin host. GPU render-pass extension execution,
Fog of War, broad gameplay plugin examples, and full install/build workflows are tracked in the
[roadmap](../roadmap/plugin-system-implementation.md); check its boxes and handoffs before
assuming those capabilities are complete.
