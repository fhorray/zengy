//! Official application composition for the integrated SDK.

const std = @import("std");
const engine = @import("engine");
const default_plugins = @import("default_plugins");
const window_sdl3 = @import("window_sdl3");
const input = @import("input");
const input_haptics = @import("input_haptics");
const input_sdl3 = @import("input_sdl3");
const graphics_wgpu = @import("graphics_wgpu");
const draw_2d = @import("draw_2d");
const gpu_3d = @import("gpu_3d");
const render_3d = @import("render_3d");
const profile_config = @import("profiles.zig");
const build_options = @import("build_options");

/// Profile requested by the application.
pub const Profile = profile_config.Profile;

/// Startup configuration validated before any module is registered.
pub const Config = struct {
    /// Selected profile. Defaults to the profile configured with `-Dzengy-profile`.
    profile: Profile = compiledProfile(),
};

/// Returns the profile selected when this SDK module was built.
pub fn compiledProfile() Profile {
    return std.meta.stringToEnum(Profile, build_options.compiled_profile) orelse unreachable;
}

/// Checks that the requested profile is available in this SDK build.
pub fn validate(config: Config) !void {
    if (config.profile == .desktop and compiledProfile() != .desktop) {
        return error.DesktopProfileNotEnabled;
    }
}

/// Registers the official module composition for the selected profile.
///
/// Desktop composition preserves the existing visual-3d provider set. Headless
/// composition uses the standard optional module bundle and never initializes SDL3 or wgpu.
pub fn registerModules(app: *engine.App, config: Config) !void {
    try validate(config);
    if (compiledProfile() == .headless) {
        return default_plugins.registerDefaultModules(app);
    }
    switch (config.profile) {
        .headless => try default_plugins.registerDefaultModules(app),
        .desktop => {
            try app.registerModule(window_sdl3.module());
            try app.registerModule(input_haptics.module());
            try app.registerModule(input.module());
            try app.registerModule(input_sdl3.module());
            try app.registerModule(graphics_wgpu.module());
            try default_plugins.registerSimulationModules(app);
            try app.registerModule(draw_2d.module());
            try app.registerModule(gpu_3d.module());
            try app.registerModule(render_3d.module());
        },
    }
}

test "desktop bootstrap registers canonical input modules" {
    if (compiledProfile() == .desktop) {
        var app = engine.App.init(std.testing.allocator, .{});
        defer app.deinit();
        try registerModules(&app, .{ .profile = .desktop });
        try std.testing.expectEqual(engine.module_registry.ModuleLifecycleState.discovered, app.modules.getState("official.input").?);
        try std.testing.expectEqual(engine.module_registry.ModuleLifecycleState.discovered, app.modules.getState("official.input.sdl3").?);
        try std.testing.expectEqual(engine.module_registry.ModuleLifecycleState.discovered, app.modules.getState("official.input.haptics").?);
        try std.testing.expectEqual(engine.module_registry.ModuleLifecycleState.discovered, app.modules.getState("official.prefab").?);
        try std.testing.expectEqual(engine.module_registry.ModuleLifecycleState.discovered, app.modules.getState("official.physics").?);
        try std.testing.expectEqual(engine.module_registry.ModuleLifecycleState.discovered, app.modules.getState("official.scene").?);
    }
}

test "headless build rejects desktop profile clearly" {
    if (compiledProfile() == .headless) {
        try @import("std").testing.expectError(error.DesktopProfileNotEnabled, validate(.{ .profile = .desktop }));
    }
}

test "headless bootstrap initializes the standard bundle" {
    if (compiledProfile() == .headless) {
        var app = engine.App.init(std.testing.allocator, .{});
        defer app.deinit();
        try registerModules(&app, .{});
        try app.initialize();
        try std.testing.expect(app.services.hasService("engine.window", 1));
        try std.testing.expect(app.services.hasService("engine.graphics.device", 1));
        try std.testing.expect(app.services.hasService("engine.prefab", 1));
        try std.testing.expect(app.services.hasService("engine.physics", 1));
    }
}
