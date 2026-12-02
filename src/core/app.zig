//! Core Application Lifecycle Coordinator (`core/app`).
//!
//! `App` owns the root engine subsystems: `World`, `Scheduler`, `CommandBuffer`,
//! `EventBus`, `ResourceRegistry`, `ServiceRegistry`, `ModuleRegistry`, `TypeRegistry`,
//! `Diagnostics`, and the optional C ABI `PluginHost`.
//!
//! Lifecycle states:
//! `created -> configured -> initialized -> running -> stopping -> stopped`
//!
//! Responsibilities:
//! - Resolves and builds registered modules in topological order.
//! - Rolls back already-initialized modules in reverse order if startup fails.
//! - Drives the headless simulation loop (`run`, `tick`) or delegates stepping to an external loop.
//! - Tears down modules and native plugins deterministically in reverse order on `shutdown()`.

const std = @import("std");
const world_mod = @import("world.zig");
const scheduler_mod = @import("scheduler.zig");
const commands_mod = @import("commands.zig");
const events_mod = @import("events.zig");
const resources_mod = @import("resources.zig");
const service_mod = @import("service_registry.zig");
const module_mod = @import("module_registry.zig");
const reflection_mod = @import("reflection.zig");
const diagnostics_mod = @import("diagnostics.zig");
const time_mod = @import("time.zig");
const abi_mod = @import("abi.zig");

/// Explicit lifecycle state machine for an `App` instance.
pub const AppState = enum {
    created,
    configured,
    initialized,
    running,
    stopping,
    stopped,
};

/// Configuration parameters for `App.init`.
pub const AppConfig = struct {
    /// Fixed timestep duration in seconds for the `.fixed_update` stage.
    fixed_dt: f64 = 1.0 / 60.0,
    /// Maximum number of fixed-update steps executed per frame to prevent spiral-of-death.
    max_fixed_steps: u32 = 8,
    /// Optional frame limit for headless runs and deterministic tests (`null` = run until `quit()`).
    max_frames: ?u64 = null,
    /// Maximum number of queued events before applying `event_overflow_policy`.
    event_queue_capacity: usize = 1024,
    /// Strategy used when `EventBus` reaches `event_queue_capacity`.
    event_overflow_policy: events_mod.OverflowPolicy = .drop_newest,
    /// Maximum number of log records retained in the `Diagnostics` ring buffer.
    log_capacity: usize = 256,
    /// Minimum wall-clock duration of a `runRealtime` frame in nanoseconds. The loop sleeps for the
    /// remainder so it does not spin a CPU core; `0` disables pacing (e.g. when vsync paces frames).
    min_frame_ns: u64 = 0,
    /// Opt-in parallel scheduler execution for `.worker`/`.any` systems.
    enable_parallel: bool = false,
    /// Optional worker limit when `enable_parallel` is true (`null` uses default CPU-scaled limit).
    parallel_threads: ?usize = null,
};

/// Root application container composing all core subsystems.
pub const App = struct {
    allocator: std.mem.Allocator,
    config: AppConfig,
    state: AppState,
    world: world_mod.World,
    scheduler: scheduler_mod.Scheduler,
    commands: commands_mod.CommandBuffer,
    events: events_mod.EventBus,
    resources: resources_mod.ResourceRegistry,
    services: service_mod.ServiceRegistry,
    modules: module_mod.ModuleRegistry,
    types: reflection_mod.TypeRegistry,
    diagnostics: diagnostics_mod.Diagnostics,
    plugin_host: ?*abi_mod.PluginHost,
    parallel_io: ?*std.Io.Threaded = null,
    should_quit: bool,

    /// Initializes a new headless `App` without allocating any optional UI, GPU, or VM resources.
    pub fn init(allocator: std.mem.Allocator, config: AppConfig) App {
        var sched = scheduler_mod.Scheduler.init(allocator);
        sched.fixed_dt = config.fixed_dt;
        sched.max_fixed_steps = config.max_fixed_steps;

        return .{
            .allocator = allocator,
            .config = config,
            .state = .created,
            .world = world_mod.World.init(allocator, .{ .index = 0, .generation = 1 }),
            .scheduler = sched,
            .commands = commands_mod.CommandBuffer.init(allocator),
            .events = events_mod.EventBus.init(allocator, config.event_queue_capacity, config.event_overflow_policy),
            .resources = resources_mod.ResourceRegistry.init(allocator),
            .services = service_mod.ServiceRegistry.init(allocator),
            .modules = module_mod.ModuleRegistry.init(allocator),
            .types = reflection_mod.TypeRegistry.init(allocator),
            .diagnostics = diagnostics_mod.Diagnostics.init(allocator, config.log_capacity),
            .plugin_host = null,
            .should_quit = false,
        };
    }

    /// Shuts down the application if still active and releases all owned subsystems.
    pub fn deinit(self: *App) void {
        if (self.state == .initialized or self.state == .running) {
            self.shutdown();
        }
        // Unload external C ABI plugins if shutdown() was not called (e.g. failed startup).
        if (self.plugin_host) |host| {
            host.deinit();
            self.plugin_host = null;
        }
        self.modules.deinit();
        self.services.deinit();
        self.types.deinit();
        self.resources.deinit();
        self.events.deinit();
        self.commands.deinit();
        self.scheduler.deinit();
        if (self.parallel_io) |pio| {
            pio.deinit();
            self.allocator.destroy(pio);
            self.parallel_io = null;
        }
        self.world.deinit();
        self.diagnostics.deinit();
    }

    /// Lazily creates the C ABI `PluginHost` only when dynamic native plugins are used.
    pub fn ensurePluginHost(self: *App) !*abi_mod.PluginHost {
        if (self.plugin_host) |host| return host;
        const host = try abi_mod.PluginHost.init(
            self.allocator,
            &self.world,
            &self.diagnostics,
            &self.services,
            &self.events,
            &self.types,
        );
        self.plugin_host = host;
        return host;
    }

    /// Registers an optional `Module` to participate in topological resolution.
    pub fn registerModule(self: *App, module: module_mod.Module) !void {
        if (self.state != .created and self.state != .configured) return error.InvalidAppState;
        try self.modules.register(module);
        self.state = .configured;
    }

    /// Registers a statically known Zig plugin through the module lifecycle adapter.
    ///
    /// `Plugin.build(app)` is required. Optional `start(app) !void`, `stop(app) void`,
    /// and `rollback(app) void` hooks are forwarded to the module registry. Plugins are
    /// identified by their Zig type name; registering the same plugin type twice returns
    /// `DuplicateModule`. Registration is allowed only before initialization.
    pub fn addPlugin(self: *App, comptime Plugin: type) !void {
        try self.registerModule(PluginModule(Plugin).module());
    }

    fn PluginModule(comptime Plugin: type) type {
        return struct {
            const adapter = @This();
            const plugin_id = std.fmt.comptimePrint("zig.plugin:{s}", .{@typeName(Plugin)});

            fn appFrom(raw_app: *anyopaque) *App {
                return @ptrCast(@alignCast(raw_app));
            }

            fn build(raw_app: *anyopaque) anyerror!void {
                try Plugin.build(appFrom(raw_app));
            }

            fn rollback(raw_app: *anyopaque) void {
                if (@hasDecl(Plugin, "rollback")) Plugin.rollback(appFrom(raw_app));
            }

            fn start(raw_app: *anyopaque) anyerror!void {
                if (@hasDecl(Plugin, "start")) try Plugin.start(appFrom(raw_app));
            }

            fn stop(raw_app: *anyopaque) void {
                if (@hasDecl(Plugin, "stop")) Plugin.stop(appFrom(raw_app));
            }

            fn module() module_mod.Module {
                return .{
                    .descriptor = .{ .id = plugin_id, .version = "1" },
                    .build = adapter.build,
                    .rollback = if (@hasDecl(Plugin, "rollback")) adapter.rollback else null,
                    .start = if (@hasDecl(Plugin, "start")) adapter.start else null,
                    .stop = if (@hasDecl(Plugin, "stop")) adapter.stop else null,
                };
            }
        };
    }

    /// Pre-registers a Zig component type in the `World`.
    pub fn registerComponent(self: *App, comptime T: type) !world_mod.ComponentTypeId {
        return self.world.registerComponent(T);
    }

    /// Registers a system descriptor in the `Scheduler`.
    pub fn addSystem(self: *App, desc: scheduler_mod.SystemDescriptor) !void {
        try self.scheduler.addSystem(desc);
    }

    /// Constructs a `SystemContext` for the current frame delta time.
    pub fn makeSystemContext(self: *App, dt: f32) scheduler_mod.SystemContext {
        return .{
            .world = &self.world,
            .commands = &self.commands,
            .events = &self.events,
            .resources = &self.resources,
            .diagnostics = &self.diagnostics,
            .dt = dt,
            .fixed_dt = @floatCast(self.scheduler.fixed_dt),
        };
    }

    /// Resolves and builds all modules, starts them, compiles schedules, and runs `.startup`.
    pub fn initialize(self: *App) !void {
        if (self.state == .stopped or self.state == .stopping) return error.InvalidAppState;
        if (self.state == .initialized or self.state == .running) return;

        // Systems registered by modules that later fail are removed again so a failed
        // initialize leaves the scheduler as it was.
        const sched_checkpoint = self.scheduler.checkpoint();
        errdefer self.scheduler.rollbackTo(sched_checkpoint);

        try self.modules.buildAll(self);
        self.state = .configured;

        errdefer self.state = .stopped;
        try self.modules.startAll(self);
        errdefer self.modules.stopAll(self);

        if (self.config.enable_parallel and self.parallel_io == null) {
            const pio = try self.allocator.create(std.Io.Threaded);
            errdefer self.allocator.destroy(pio);
            pio.* = if (self.config.parallel_threads) |n|
                std.Io.Threaded.init(self.allocator, .{ .async_limit = .limited(n) })
            else
                std.Io.Threaded.init(self.allocator, .{});
            self.parallel_io = pio;
            self.scheduler.setParallel(pio.io());
        }

        if (!self.resources.contains(time_mod.Time)) {
            try self.resources.insert(time_mod.Time, .{
                .fixed_delta_s = @floatCast(self.scheduler.fixed_dt),
            });
        }

        try self.scheduler.buildAll();

        var ctx = self.makeSystemContext(0.0);
        try self.scheduler.runStage(.startup, &ctx);
        _ = self.events.drain();

        self.state = .initialized;
    }

    /// Advances the application by one frame of duration `frame_dt` seconds.
    pub fn tick(self: *App, frame_dt: f64) !void {
        if (self.state == .created or self.state == .configured) {
            try self.initialize();
        }
        if (self.state == .initialized) {
            self.state = .running;
        }
        if (self.state != .running) return error.InvalidAppState;

        if (self.resources.get(time_mod.Time)) |t| {
            t.advance(@floatCast(frame_dt), @floatCast(self.scheduler.fixed_dt));
        }
        var ctx = self.makeSystemContext(@floatCast(frame_dt));
        _ = try self.scheduler.stepFrame(frame_dt, &ctx);
        self.diagnostics.frame_count += 1;
        if (std.math.isFinite(frame_dt) and frame_dt >= 0.0) {
            self.diagnostics.last_frame_ns = @intFromFloat(frame_dt * 1_000_000_000.0);
        }
    }

    /// Advances the application by exactly one `.fixed_update` tick deterministically.
    pub fn tickFixed(self: *App) !void {
        if (self.state == .created or self.state == .configured) {
            try self.initialize();
        }
        if (self.state == .initialized) {
            self.state = .running;
        }
        if (self.state != .running) return error.InvalidAppState;

        if (self.resources.get(time_mod.Time)) |t| {
            t.advance(@floatCast(self.scheduler.fixed_dt), @floatCast(self.scheduler.fixed_dt));
        }
        var ctx = self.makeSystemContext(@floatCast(self.scheduler.fixed_dt));
        try self.scheduler.stepFixedTick(&ctx);
        self.diagnostics.frame_count += 1;
    }

    /// Initializes the app and runs the deterministic headless loop until `quit()` or `config.max_frames` is reached.
    pub fn run(self: *App) !void {
        try self.initialize();
        self.state = .running;
        // A failing frame must still stop modules in reverse order instead of leaking them to deinit.
        errdefer self.shutdown();

        var frame: u64 = 0;
        while (!self.should_quit) {
            if (self.config.max_frames) |limit| {
                if (frame >= limit) break;
            }
            try self.tick(self.config.fixed_dt);
            frame += 1;
        }

        self.shutdown();
    }

    /// Initializes the app and runs a monotonic real-time loop using `io` clock until `quit()` or `config.max_frames`.
    pub fn runRealtime(self: *App, io: std.Io) !void {
        try self.initialize();
        self.state = .running;
        errdefer self.shutdown();

        var last = std.Io.Clock.now(.awake, io);
        var frame: u64 = 0;
        while (!self.should_quit) {
            if (self.config.max_frames) |limit| {
                if (frame >= limit) break;
            }
            const now = std.Io.Clock.now(.awake, io);
            const raw_dt = @as(f64, @floatFromInt(last.durationTo(now).nanoseconds)) / 1_000_000_000.0;
            last = now;
            const dt = @min(@max(raw_dt, 0.0), 0.25);
            try self.tick(dt);
            frame += 1;

            if (self.config.min_frame_ns > 0) {
                const spent = now.durationTo(std.Io.Clock.now(.awake, io)).nanoseconds;
                const budget: i96 = @intCast(self.config.min_frame_ns);
                if (spent < budget) {
                    // Cancelation only shortens the pause; the next frame measures real elapsed time.
                    std.Io.sleep(io, .fromNanoseconds(budget - spent), .awake) catch {};
                }
            }
        }

        self.shutdown();
    }

    /// Signals the main loop to exit after the current frame completes.
    pub fn quit(self: *App) void {
        self.should_quit = true;
    }

    /// Executes `.shutdown` systems, drains remaining events, and stops modules in reverse order.
    pub fn shutdown(self: *App) void {
        if (self.state == .stopped or self.state == .stopping) return;
        self.state = .stopping;

        var ctx = self.makeSystemContext(0.0);
        self.scheduler.runStage(.shutdown, &ctx) catch {};
        _ = self.events.drain();

        // Unload external C ABI plugins before stopping modules and unregistering their services.
        if (self.plugin_host) |host| {
            host.deinit();
            self.plugin_host = null;
        }

        self.modules.stopAll(self);
        self.state = .stopped;
    }
};
