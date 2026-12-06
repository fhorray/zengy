const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const sdk = b.dependency("zengy", .{ .target = target, .optimize = optimize });
    const navigation = b.dependency("navigation_recast", .{ .target = target, .optimize = optimize });
    const jolt = b.dependency("physics_jolt", .{ .target = target, .optimize = optimize });

    const test_module = b.createModule(.{
        .root_source_file = b.path("src/navigation_jolt_tests.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .link_libcpp = true,
    });
    test_module.addImport("engine", sdk.module("engine"));
    test_module.addImport("zengy", sdk.module("zengy"));
    test_module.addImport("physics", sdk.module("physics"));
    test_module.addImport("character", sdk.module("character"));
    test_module.addImport("navigation_recast", navigation.module("navigation_recast"));
    test_module.addImport("physics_jolt", jolt.module("physics_jolt"));

    const tests = b.addTest(.{ .root_module = test_module });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run navigation with the real Jolt character controller");
    test_step.dependOn(&run_tests.step);
}
