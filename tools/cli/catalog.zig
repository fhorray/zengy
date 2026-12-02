//! Official optional plugin packages.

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

pub fn findOfficialPackage(name: []const u8) ?OfficialPackageInfo {
    for (OFFICIAL_PACKAGES) |pkg| {
        if (std.mem.eql(u8, pkg.name, name)) return pkg;
    }
    return null;
}

/// Directory of an official plugin package below `packages/`.
pub fn packageDir(name: []const u8) []const u8 {
    if (std.mem.eql(u8, name, "physics-jolt")) return "physics/jolt";
    if (std.mem.eql(u8, name, "physics-rapier")) return "physics/rapier";
    return name;
}

test "only optional integrations are installable packages" {
    try std.testing.expect(findOfficialPackage("camera") == null);
    try std.testing.expect(findOfficialPackage("physics-jolt") != null);
}
