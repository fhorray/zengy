//! Official native plugin packages and integrated SDK feature aliases.

const std = @import("std");

pub const OfficialPackageInfo = struct {
    name: []const u8,
    entry: []const u8,
    summary: []const u8,
    third_party: ?[]const u8 = null,
};

/// Native solver plugins remain independently installable. Engine facilities are supplied by
/// the integrated SDK and are intentionally absent from this catalog.
pub const OFFICIAL_PACKAGES = [_]OfficialPackageInfo{
    .{ .name = "physics-jolt", .entry = "src/physics_jolt.zig", .summary = "JoltPhysics v5.7.0 3D solver backend" },
    .{ .name = "physics-rapier", .entry = "src/physics_rapier.zig", .summary = "Rapier3D (Rust) solver backend (requires cargo/rustc)" },
};

/// A legacy package name that now resolves through the integrated SDK facade.
pub const IntegratedFeature = struct {
    name: []const u8,
    namespace: []const u8,
};

pub const INTEGRATED_FEATURES = [_]IntegratedFeature{
    .{ .name = "window", .namespace = "zengy.window" },
    .{ .name = "window-sdl3", .namespace = "zengy.window_sdl3" },
    .{ .name = "graphics", .namespace = "zengy.graphics" },
    .{ .name = "graphics-wgpu", .namespace = "zengy.graphics_wgpu" },
    .{ .name = "scene", .namespace = "zengy.scene" },
    .{ .name = "prefab", .namespace = "zengy.prefab" },
    .{ .name = "physics", .namespace = "zengy.physics" },
    .{ .name = "render-2d", .namespace = "zengy.render_2d" },
    .{ .name = "render-3d", .namespace = "zengy.render_3d" },
    .{ .name = "render-prism", .namespace = "zengy.prism" },
    .{ .name = "render-helios", .namespace = "zengy.helios" },
    .{ .name = "gizmos", .namespace = "zengy.gizmos" },
    .{ .name = "shapes", .namespace = "zengy.shapes" },
    .{ .name = "dev-tools", .namespace = "zengy.dev_tools" },
    .{ .name = "picking", .namespace = "zengy.picking" },
    .{ .name = "remote", .namespace = "zengy.remote" },
    .{ .name = "log", .namespace = "zengy.log" },
    .{ .name = "camera", .namespace = "zengy.camera" },
    .{ .name = "input", .namespace = "zengy.input" },
    .{ .name = "input-haptics", .namespace = "zengy.input_haptics" },
    .{ .name = "input-sdl3", .namespace = "zengy.input_sdl3" },
    .{ .name = "text", .namespace = "zengy.text" },
    .{ .name = "ui-core", .namespace = "zengy.ui_core" },
    .{ .name = "ui-markup", .namespace = "zengy.ui_markup" },
    .{ .name = "ui-widgets", .namespace = "zengy.ui_widgets" },
    .{ .name = "ui-plume", .namespace = "zengy.ui_plume" },
    .{ .name = "scripting-host", .namespace = "zengy.scripting_host" },
    .{ .name = "scripting-lua", .namespace = "zengy.scripting_lua" },
    .{ .name = "scripting-python", .namespace = "zengy.scripting_python" },
    .{ .name = "state", .namespace = "zengy.state" },
    .{ .name = "audio", .namespace = "zengy.audio" },
    .{ .name = "audio-sdl3", .namespace = "zengy.audio_sdl3" },
    .{ .name = "assets", .namespace = "zengy.assets" },
    .{ .name = "testing", .namespace = "zengy.testing" },
    .{ .name = "default-plugins", .namespace = "zengy.default_plugins" },
};

pub fn findOfficialPackage(name: []const u8) ?OfficialPackageInfo {
    for (OFFICIAL_PACKAGES) |pkg| {
        if (std.mem.eql(u8, pkg.name, name)) return pkg;
    }
    return null;
}

pub fn findIntegratedFeature(name: []const u8) ?IntegratedFeature {
    for (INTEGRATED_FEATURES) |feature| {
        if (std.mem.eql(u8, feature.name, name)) return feature;
    }
    return null;
}

/// Directory of an official plugin package below `packages/`.
pub fn packageDir(name: []const u8) []const u8 {
    if (std.mem.eql(u8, name, "physics-jolt")) return "physics/jolt";
    if (std.mem.eql(u8, name, "physics-rapier")) return "physics/rapier";
    return name;
}

test "integrated features are aliases, not installable packages" {
    try std.testing.expectEqualStrings("zengy.camera", findIntegratedFeature("camera").?.namespace);
    try std.testing.expect(findOfficialPackage("camera") == null);
    try std.testing.expect(findOfficialPackage("physics-jolt") != null);
    try std.testing.expect(findIntegratedFeature("physics-jolt") == null);
}
