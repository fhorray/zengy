#!/usr/bin/env python3
"""Replace monorepo package downloads with a reviewed registry snapshot."""
import json
from pathlib import Path
import re
import sys

registry_path = Path(sys.argv[1])
registry_revision = sys.argv[2]
assert re.fullmatch(r"[0-9a-f]{40}", registry_revision)
registry = json.loads(registry_path.read_text())
assert registry["schema_version"] == 1
engine_version = "0.3.0"
bundled = {"character", "scripting-python", "ui-markup", "remote"}
kinds = {"native-plugin": "native_plugin", "zig-module": "zig_module", "runtime-provider": "runtime_provider"}

header = '''//! Official package catalog generated from the pinned zengyengine registry.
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

'''
header += 'pub const registry_revision = "' + registry_revision + '";\n'
header += 'pub const engine_version = "' + engine_version + '";\n\n'
header += 'pub const OFFICIAL_PACKAGES = [_]OfficialPackageInfo{\n'
seen = set()
for package in registry["packages"]:
    name = package["name"]
    assert re.fullmatch(r"[a-z][a-z0-9-]*", name) and name not in seen
    seen.add(name)
    assert package["repository"] == "https://github.com/zengyengine/" + name
    assert re.fullmatch(r"[a-z][a-z0-9_]*", package["module"])
    releases = [r for r in package["releases"] if r["engine_version"] == engine_version]
    # Prefer the pinned candidate selected by the maintainer for this SDK, not a mutable branch.
    selected = package.get("source")
    candidate = True
    if package["status"] == "available" and releases:
        selected = releases[-1]
        candidate = False
    assert selected is not None and selected["engine_version"] == engine_version, name
    assert re.fullmatch(r"[0-9a-f]{40}", selected["commit"])
    assert selected["url"] == package["repository"] + "/archive/" + selected["commit"] + ".tar.gz"
    assert re.fullmatch(r"[A-Za-z0-9_.-]+", selected["zig_hash"])
    fields = {"name": name, "module": package["module"], "summary": package["description"], "repository": package["repository"], "commit": selected["commit"], "zig_hash": selected["zig_hash"], "url": selected["url"], "engine_version": engine_version}
    header += "    .{\n"
    for key, value in fields.items():
        assert value.isascii()
        header += f"        .{key} = {json.dumps(value)},\n"
    header += f'        .kind = .{kinds[package["kind"]]},\n'
    header += f'        .bundled = {str(name in bundled).lower()},\n'
    header += f'        .candidate = {str(candidate).lower()},\n    }},\n'
header += '''};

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
'''
Path("tools/cli/catalog.zig").write_text(header)
Path("tools/cli/registry.snapshot.json").write_text(json.dumps(registry, indent=2) + "\n")
Path("tools/cli/registry.revision").write_text(registry_revision + "\n")

p = Path("tools/cli/install.zig")
data = p.read_text()
data = data.replace('const packageDir = @import("catalog.zig").packageDir;\n', "")
start = data.index("/// Git ref")
end = data.index("/// Runs the install flow declared", start)
data = data[:start] + r'''/// Verify that the immutable package archive matches the hash recorded by the official registry.
fn verifyPackageArchive(allocator: std.mem.Allocator, io: std.Io, pkg: OfficialPackageInfo) !void {
    const result = try std.process.run(allocator, io, .{ .argv = &.{ "zig", "fetch", pkg.url } });
    defer allocator.free(result.stdout);
    defer allocator.free(result.stderr);
    switch (result.term) {
        .exited => |code| if (code != 0) {
            std.debug.print("Package archive verification failed: {s}\n", .{result.stderr});
            return error.PackageDownloadFailed;
        },
        else => return error.PackageDownloadFailed,
    }
    const hash = std.mem.trim(u8, result.stdout, " \t\r\n");
    if (!std.mem.eql(u8, hash, pkg.zig_hash)) {
        std.debug.print("Package hash mismatch for '{s}': expected {s}, got {s}\n", .{ pkg.name, pkg.zig_hash, hash });
        return error.PackageHashMismatch;
    }
}

/// Materialize the verified native plugin revision in an isolated, commit-addressed cache.
fn installNativeOfficial(allocator: std.mem.Allocator, io: std.Io, pkg: OfficialPackageInfo) !void {
    const cache_dir = try std.fmt.allocPrint(allocator, ".zengy/cache/official/{s}/{s}", .{ pkg.name, pkg.commit });
    defer allocator.free(cache_dir);
    try std.Io.Dir.cwd().createDirPath(io, cache_dir);
    if (!fileExists(allocator, io, cache_dir, ".git")) {
        try runArgvIn(allocator, io, &.{ "git", "init", "." }, cache_dir);
    } else {
        const status = try std.process.run(allocator, io, .{
            .argv = &.{ "git", "status", "--porcelain", "--untracked-files=all" },
            .cwd = .{ .path = cache_dir },
        });
        defer allocator.free(status.stdout);
        defer allocator.free(status.stderr);
        switch (status.term) {
            .exited => |code| if (code != 0) return error.PackageCacheInvalid,
            else => return error.PackageCacheInvalid,
        }
        if (status.stdout.len != 0) return error.PackageCacheModified;
    }
    try runArgvIn(allocator, io, &.{ "git", "fetch", "--depth=1", pkg.repository, pkg.commit }, cache_dir);
    try runArgvIn(allocator, io, &.{ "git", "checkout", "--detach", pkg.commit }, cache_dir);
    try compileAndInstallPluginDir(allocator, io, cache_dir, pkg.name);
    try provisionPackageDir(allocator, io, cache_dir);
}

pub fn installOfficialPackage(allocator: std.mem.Allocator, io: std.Io, pkg: OfficialPackageInfo) !void {
    if (pkg.bundled) {
        std.debug.print("[zengy] '{s}' is already composed into this SDK from its official repository ({s}).\n", .{ pkg.name, pkg.commit });
        return;
    }
    if (pkg.candidate) {
        std.debug.print("[zengy] Using a pinned migration candidate for '{s}', not a published release.\n", .{pkg.name});
    }
    if (pkg.kind != .native_plugin and !cwdFileExists(io, "build.zig.zon")) {
        std.debug.print("'{s}' is a Zig source module and requires a Zig project; it is not a dynamic runtime plugin.\n", .{pkg.name});
        return error.ZigProjectRequired;
    }
    try verifyPackageArchive(allocator, io, pkg);
    switch (pkg.kind) {
        .native_plugin => try installNativeOfficial(allocator, io, pkg),
        .zig_module, .runtime_provider => {
            const save_flag = try std.fmt.allocPrint(allocator, "--save={s}", .{pkg.module});
            defer allocator.free(save_flag);
            try runArgv(allocator, io, &.{ "zig", "fetch", save_flag, pkg.url });
            std.debug.print("Added pinned dependency '{s}'. Use b.dependency(\"{s}\", .{{ .target = target, .optimize = optimize }}).module(\"{s}\") in build.zig.\n", .{ pkg.name, pkg.module, pkg.module });
        },
    }
}

''' + data[end:]
p.write_text(data)

p = Path("tools/cli/main.zig")
data = p.read_text()
data = data.replace('        if (init.environ_map.get("ZENGY_REF")) |r| install.g_ref = r;\n', "")
data = data.replace('                install.g_ref = a["--ref=".len..];', '                std.debug.print("Official package versions are pinned by the registry; --ref is no longer supported.\\n", .{});\n                return error.UnsupportedPackageRef;')
data = data.replace(" [--ref=<branch>]", "")
data = data.replace('Official optional plugin packages (install with: zengy add <name>):\\n', 'Official packages from the pinned registry (zengy add <name>):\\n')
data = data.replace('std.debug.print("  - {s:<18} {s}\\n", .{ pkg.name, pkg.summary });', 'std.debug.print("  - {s:<18} {s} [{s}{s}]\\n", .{ pkg.name, pkg.summary, @tagName(pkg.kind), if (pkg.bundled) ", bundled" else if (pkg.candidate) ", candidate" else "" });')
p.write_text(data)

for project in ("install-test", "jolt-test"):
    for name in ("game.toml", "plugins.txt"):
        p = Path("tests/projects") / project / name
        p.write_text(p.read_text().replace("../../packages/physics/jolt", "physics-jolt"))
