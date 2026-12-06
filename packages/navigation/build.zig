const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const sdk = b.dependency("zengy", .{ .target = target, .optimize = optimize });
    const zrecast = b.dependency("zrecast", .{ .target = target, .optimize = optimize });

    const navigation_mod = b.addModule("navigation_recast", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .link_libcpp = true,
    });
    navigation_mod.addImport("engine", sdk.module("engine"));
    navigation_mod.addImport("zengy", sdk.module("zengy"));
    navigation_mod.addImport("character", sdk.module("character"));
    navigation_mod.addImport("zrecast", zrecast.module("zrecast"));

    const test_mod = b.createModule(.{
        .root_source_file = b.path("tests/navigation_tests.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .link_libcpp = true,
    });
    test_mod.addImport("engine", sdk.module("engine"));
    test_mod.addImport("zengy", sdk.module("zengy"));
    test_mod.addImport("character", sdk.module("character"));
    test_mod.addImport("navigation_recast", navigation_mod);
    test_mod.addImport("zrecast", zrecast.module("zrecast"));
    const tests = b.addTest(.{ .root_module = test_mod });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run Recast navigation provider tests");
    test_step.dependOn(&run_tests.step);

    const example_mod = b.createModule(.{
        .root_source_file = b.path("examples/village.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .link_libcpp = true,
    });
    example_mod.addImport("engine", sdk.module("engine"));
    example_mod.addImport("zengy", sdk.module("zengy"));
    example_mod.addImport("character", sdk.module("character"));
    example_mod.addImport("navigation_recast", navigation_mod);
    example_mod.addImport("zrecast", zrecast.module("zrecast"));
    const example = b.addExecutable(.{ .name = "navigation-village", .root_module = example_mod });
    const run_example = b.addRunArtifact(example);
    const example_step = b.step("run-village", "Run the headless village navigation example");
    example_step.dependOn(&run_example.step);
}
