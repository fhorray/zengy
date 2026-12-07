//! Official package catalog generated from the pinned zengyengine registry.
const std = @import("std");

pub const PackageKind = enum { native_plugin, zig_module, runtime_provider };

pub const OfficialPackageInfo = struct {
    name: []const u8,
    module: []const u8,
    summary: []const u8,
    repository: []const u8,
    commit: []const u8,
    zig_hash: []const u8,
    url: []const u8,
    engine_version: []const u8,
    kind: PackageKind,
    bundled: bool,
    candidate: bool,
};

pub const registry_revision = "777b0cc8243297e73d3b74e224d2cc8dbe144c9c";
pub const engine_version = "0.3.0";

pub const OFFICIAL_PACKAGES = [_]OfficialPackageInfo{
    .{
        .name = "character",
        .module = "character",
        .summary = "Backend-neutral character controller",
        .repository = "https://github.com/zengyengine/character",
        .commit = "d19aa4ef4af7611704b43c8b8614ea08d172b6fb",
        .zig_hash = "character-0.1.0-nz3rAQ39AQB10vfThuAkndGNk38HM3ysxU9kbgGcFQdM",
        .url = "https://github.com/zengyengine/character/archive/d19aa4ef4af7611704b43c8b8614ea08d172b6fb.tar.gz",
        .engine_version = "0.3.0",
        .kind = .zig_module,
        .bundled = true,
        .candidate = true,
    },
    .{
        .name = "navigation",
        .module = "navigation_recast",
        .summary = "Recast and Detour navigation provider",
        .repository = "https://github.com/zengyengine/navigation",
        .commit = "653a64c632e03c9bdeb35a5a3c939e5c3f01df97",
        .zig_hash = "navigation_recast-0.1.0-9ZaHqw8cMQC2EZvsMX5wm1Ih0SAzgusGKBW_OXKC5_xS",
        .url = "https://github.com/zengyengine/navigation/archive/653a64c632e03c9bdeb35a5a3c939e5c3f01df97.tar.gz",
        .engine_version = "0.3.0",
        .kind = .zig_module,
        .bundled = false,
        .candidate = true,
    },
    .{
        .name = "physics-jolt",
        .module = "physics_jolt",
        .summary = "Jolt Physics backend",
        .repository = "https://github.com/zengyengine/physics-jolt",
        .commit = "59373d9d87b84a79b7b0aafea6b8a8a3755533bb",
        .zig_hash = "physics_jolt-0.1.0-9bVLxH0BBQCfHDXirqBOVAa_fWleFMBcRjFLhhEp23fI",
        .url = "https://github.com/zengyengine/physics-jolt/archive/59373d9d87b84a79b7b0aafea6b8a8a3755533bb.tar.gz",
        .engine_version = "0.3.0",
        .kind = .native_plugin,
        .bundled = false,
        .candidate = true,
    },
    .{
        .name = "scripting-python",
        .module = "scripting_python",
        .summary = "PocketPy scripting provider",
        .repository = "https://github.com/zengyengine/scripting-python",
        .commit = "9ca40968d24db7ce59160f19263761fb4dc3a569",
        .zig_hash = "scripting_python-0.1.0-vcSWnGG-FACyQjUOKrFugJOiGQVnxrwOUJr6Ngdk3368",
        .url = "https://github.com/zengyengine/scripting-python/archive/9ca40968d24db7ce59160f19263761fb4dc3a569.tar.gz",
        .engine_version = "0.3.0",
        .kind = .runtime_provider,
        .bundled = true,
        .candidate = true,
    },
    .{
        .name = "ui-markup",
        .module = "ui_markup",
        .summary = "Declarative UI frontend",
        .repository = "https://github.com/zengyengine/ui-markup",
        .commit = "764ef125b460a658696448ea7a5ebb974eea9a78",
        .zig_hash = "ui_markup-0.1.0-o1wDpU50AAAVoRz3b-t-5pPuOAVz7wNwDBO69x_IfJUZ",
        .url = "https://github.com/zengyengine/ui-markup/archive/764ef125b460a658696448ea7a5ebb974eea9a78.tar.gz",
        .engine_version = "0.3.0",
        .kind = .zig_module,
        .bundled = true,
        .candidate = true,
    },
    .{
        .name = "remote",
        .module = "remote",
        .summary = "Remote development and inspection",
        .repository = "https://github.com/zengyengine/remote",
        .commit = "4d370b80f7fed1692b63a6bd55b9e7c8ed69db0d",
        .zig_hash = "remote-0.1.0-SsQfWrPrAAC96VNFWvDhFG7FRTcW4kiAAKnyJtBsq9K1",
        .url = "https://github.com/zengyengine/remote/archive/4d370b80f7fed1692b63a6bd55b9e7c8ed69db0d.tar.gz",
        .engine_version = "0.3.0",
        .kind = .zig_module,
        .bundled = true,
        .candidate = true,
    },
};

pub fn findOfficialPackage(name: []const u8) ?OfficialPackageInfo {
    for (OFFICIAL_PACKAGES) |pkg| {
        if (std.mem.eql(u8, pkg.name, name)) return pkg;
    }
    return null;
}

test "registry distinguishes native, bundled and source packages" {
    try std.testing.expect(findOfficialPackage("camera") == null);
    try std.testing.expectEqual(PackageKind.native_plugin, findOfficialPackage("physics-jolt").?.kind);
    try std.testing.expect(findOfficialPackage("scripting-python").?.bundled);
    try std.testing.expectEqual(PackageKind.zig_module, findOfficialPackage("navigation").?.kind);
    try std.testing.expect(!findOfficialPackage("navigation").?.bundled);
    for (OFFICIAL_PACKAGES) |pkg| {
        try std.testing.expectEqualStrings(engine_version, pkg.engine_version);
        try std.testing.expectEqual(@as(usize, 40), pkg.commit.len);
        try std.testing.expect(pkg.zig_hash.len > 0);
    }
}
