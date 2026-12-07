#!/usr/bin/env python3
"""Finalize immutable source composition and check for obsolete repository references."""
from pathlib import Path
import re
import subprocess

pins = {
    "character_pkg": ("character", "d6592906878a7988c3efeca00109578dc1e5ef96"),
    "navigation_pkg": ("navigation", "1e816f90190a56e7d0d7530e55d519e464281a56"),
    "physics_jolt_pkg": ("physics-jolt", "6b7471cc314a15926691e0f86b13b591fcf5830e"),
    "python_pkg": ("scripting-python", "cef8e0339af850a9968bdd368112d8620c462c66"),
    "markup_pkg": ("ui-markup", "4f2c502fa215c20c0c6ab5f3c5287fc86b5c0c5e"),
    "remote_pkg": ("remote", "b418456330a82e6027949f2e498dfe65473c7a3d"),
}
for key, (repo, sha) in pins.items():
    subprocess.run(["zig", "fetch", "--save=" + key, f"https://github.com/zengyengine/{repo}/archive/{sha}.tar.gz"], check=True)
zon = Path("build.zig.zon")
data = zon.read_text()
data = data.replace('        "apps",\n', '        "apps",\n        "tools",\n        "examples",\n        "tests",\n        "benchmarks",\n        "sdk",\n')
data, n = re.subn(r'(\.physics_jolt_pkg = \.\{[^}]*?\.hash = "[^"]+",\n)', r'\1            .lazy = true,\n', data)
assert n == 1
zon.write_text(data)
# Main fixture consumes the same engine module graph, not two copies of the SDK.
p = Path("tests/projects/navigation-jolt/build.zig")
p.write_text('''const std = @import("std");
const jolt_build = @import("physics_jolt");
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const sdk = b.dependency("zengy", .{ .target = target, .optimize = optimize, .@"sdk-only" = true });
    const navigation = b.dependency("navigation_recast", .{ .@"source-only" = true });
    const jolt = b.dependency("physics_jolt", .{ .@"source-only" = true });
    const recast = navigation.builder.dependency("zrecast", .{ .target = target, .optimize = optimize });
    const engine_mod = sdk.module("engine");
    const physics_mod = sdk.module("physics");
    const zengy_mod = sdk.module("zengy");
    const character_mod = sdk.module("character");
    const nav_mod = b.createModule(.{
        .root_source_file = navigation.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .link_libcpp = true,
    });
    nav_mod.addImport("engine", engine_mod);
    nav_mod.addImport("zengy", zengy_mod);
    nav_mod.addImport("character", character_mod);
    nav_mod.addImport("zrecast", recast.module("zrecast"));
    const jolt_mod = jolt_build.createBackend(jolt.builder, target, optimize, engine_mod, physics_mod) orelse return;
    const test_module = b.createModule(.{
        .root_source_file = b.path("src/navigation_jolt_tests.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .link_libcpp = true,
    });
    test_module.addImport("engine", engine_mod);
    test_module.addImport("zengy", zengy_mod);
    test_module.addImport("physics", physics_mod);
    test_module.addImport("character", character_mod);
    test_module.addImport("navigation_recast", nav_mod);
    test_module.addImport("physics_jolt", jolt_mod);
    const tests = b.addTest(.{ .root_module = test_module });
    b.step("test", "Run navigation with Jolt character controller").dependOn(&b.addRunArtifact(tests).step);
}
''')
fixture = p.parent / "build.zig.zon"
fixture.write_text(fixture.read_text().replace('        .navigation_recast = .{ .path = "../../../packages/navigation" },\n', '').replace('        .physics_jolt = .{ .path = "../../../packages/physics/jolt" },\n', ''))
for key, pin in (("navigation_recast", pins["navigation_pkg"]), ("physics_jolt", pins["physics_jolt_pkg"])):
    repo, sha = pin
    subprocess.run(["zig", "fetch", "--save=" + key, f"https://github.com/zengyengine/{repo}/archive/{sha}.tar.gz"], cwd=p.parent, check=True)
# Update authored links and agent instructions. Historical test fixtures and generated API identifiers stay intact.
for p in Path(".").rglob("*.md"):
    if any(x in p.parts for x in (".git", "third_party", "zig-pkg", ".zig-cache", "zig-out")):
        continue
    old = p.read_text()
    new = old.replace("github.com/fhorray/zengy", "github.com/zengyengine/zengy").replace("website/blob/refac/documentation-migration/", "website/blob/main/")
    if new != old:
        p.write_text(new)
p = Path("tools/ci/check_architecture.py")
s = p.read_text().replace("see docs/contributing/repository-structure.md", "see the official website repository structure guide").replace("    if \"https://github.com/zengyengine/\" in text:\n        return  # External catalog validated against the pinned registry in CI.", '''    if "https://github.com/zengyengine/" in text:
        entries = re.findall(r'\\.name = "([\\w-]+)", \\.module = "([\\w]+)",[^\\n]*?\\.repository = "([^"]+)"', text)
        expected = {"character", "navigation", "physics-jolt", "scripting-python", "ui-markup", "remote"}
        if {name for name, _, _ in entries} != expected or len(entries) != len(expected):
            errors.append("Official registry package identities are missing or duplicated")
        for name, _, repository in entries:
            if repository != "https://github.com/zengyengine/" + name:
                errors.append(f"Invalid official package repository: {name}")
        return''')
p.write_text(s)
subprocess.run(["zig", "fmt", "build.zig.zon", "tools/cli/catalog.zig", "tools/cli/install.zig", "tools/cli/main.zig", str(fixture), "tests/projects/navigation-jolt/build.zig"], check=True)
