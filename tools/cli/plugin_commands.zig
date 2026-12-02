//! Local plugin scaffolding and manifest discovery for the `zengy plugin` CLI.

const std = @import("std");
const manifest = @import("plugin_manifest.zig");

const manifest_name = "zengy.plugin.toml";

const LocalPlugin = struct {
    id: []const u8,
    name: []const u8,
    version: []const u8,
    path: []const u8,
    invalid: ?[]const u8 = null,
};

/// Creates a minimal metadata manifest and Zig plugin type in a new directory.
/// Existing destination directories are rejected, so scaffolding never overwrites project files.
pub fn scaffold(allocator: std.mem.Allocator, io: std.Io, id: []const u8, destination: []const u8) !void {
    if (!manifest.isValidPluginId(id)) return error.InvalidPluginId;
    const parent = std.fs.path.dirname(destination) orelse ".";
    try std.Io.Dir.cwd().createDirPath(io, parent);
    try std.Io.Dir.cwd().createDir(io, destination, .default_dir);

    const src_dir = try std.fs.path.join(allocator, &.{ destination, "src" });
    defer allocator.free(src_dir);
    try std.Io.Dir.cwd().createDir(io, src_dir, .default_dir);

    const metadata_path = try std.fs.path.join(allocator, &.{ destination, manifest_name });
    defer allocator.free(metadata_path);
    const source_path = try std.fs.path.join(allocator, &.{ src_dir, "plugin.zig" });
    defer allocator.free(source_path);

    const metadata = try renderManifest(allocator, id);
    defer allocator.free(metadata);
    const source = try renderSource(allocator, id);
    defer allocator.free(source);
    try writeNewFile(io, metadata_path, metadata);
    try writeNewFile(io, source_path, source);
    std.debug.print("Created plugin scaffold '{s}' ({s}). Add the zengy dependency in build.zig.zon before building.\n", .{ destination, id });
}

/// Lists manifests at `root` and in its immediate child directories in stable ID/path order.
/// Invalid manifests are included with a diagnostic so one bad plugin does not hide its neighbors.
pub fn listLocal(allocator: std.mem.Allocator, io: std.Io, root: []const u8) !void {
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    var paths: std.ArrayList([]const u8) = .empty;
    const root_manifest = try std.fs.path.join(arena, &.{ root, manifest_name });
    if (std.Io.Dir.cwd().access(io, root_manifest, .{})) |_| {
        try paths.append(arena, root_manifest);
    } else |_| {}

    var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (entry.kind != .directory) continue;
        const child_manifest = try std.fs.path.join(arena, &.{ root, entry.name, manifest_name });
        if (std.Io.Dir.cwd().access(io, child_manifest, .{})) |_| {
            try paths.append(arena, child_manifest);
        } else |_| {}
    }

    var plugins: std.ArrayList(LocalPlugin) = .empty;
    for (paths.items) |path| {
        const contents = std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(512 * 1024)) catch |err| {
            try plugins.append(arena, .{ .id = "", .name = "", .version = "", .path = path, .invalid = @errorName(err) });
            continue;
        };
        const parsed = manifest.parse(arena, contents) catch |err| {
            try plugins.append(arena, .{ .id = "", .name = "", .version = "", .path = path, .invalid = @errorName(err) });
            continue;
        };
        try plugins.append(arena, .{ .id = parsed.id, .name = parsed.name, .version = parsed.version, .path = path });
    }

    std.mem.sort(LocalPlugin, plugins.items, {}, lessThan);
    if (plugins.items.len == 0) {
        std.debug.print("No local plugin manifests found in '{s}'.\n", .{root});
        return;
    }
    std.debug.print("Local plugins in '{s}':\n", .{root});
    for (plugins.items) |plugin| {
        if (plugin.invalid) |reason| {
            std.debug.print("  [invalid: {s}] {s}\n", .{ reason, plugin.path });
        } else {
            std.debug.print("  {s:<32} {s:<20} {s}  ({s})\n", .{ plugin.id, plugin.version, plugin.name, plugin.path });
        }
    }
}

fn lessThan(_: void, a: LocalPlugin, b: LocalPlugin) bool {
    if (a.invalid == null and b.invalid != null) return true;
    if (a.invalid != null and b.invalid == null) return false;
    if (a.invalid == null and b.invalid == null) {
        const by_id = std.mem.order(u8, a.id, b.id);
        if (by_id != .eq) return by_id == .lt;
    }
    return std.mem.order(u8, a.path, b.path) == .lt;
}

fn renderManifest(allocator: std.mem.Allocator, id: []const u8) ![]const u8 {
    return std.fmt.allocPrint(allocator,
        \\[plugin]
        \\id = "{s}"
        \\name = "{s}"
        \\version = "0.1.0"
        \\
        \\[compatibility]
        \\engine = "0.3.x"
        \\
        \\[entrypoints]
        \\runtime = "src/plugin.zig"
        \\
        \\[features]
        \\headless = true
        \\
        \\rendering = false
        \\
        \\
    , .{ id, id });
}

fn renderSource(allocator: std.mem.Allocator, id: []const u8) ![]const u8 {
    return std.fmt.allocPrint(allocator,
        \\//! Static plugin starter. Add zengy to build.zig.zon before importing `engine`.
        \\const engine = @import("engine");
        \\
        \\pub const Plugin = struct {{
        \\    /// Stable identity, also declared in zengy.plugin.toml.
        \\    pub const id = "{s}";
        \\
        \\    /// Register plugin-owned components, resources, and systems here.
        \\    pub fn build(app: *engine.App) !void {{
        \\        _ = app;
        \\    }}
        \\}};
        \\
    , .{id});
}

fn writeNewFile(io: std.Io, path: []const u8, contents: []const u8) !void {
    const file = try std.Io.Dir.cwd().createFile(io, path, .{ .exclusive = true });
    defer file.close(io);
    try file.writeStreamingAll(io, contents);
}

test "plugin scaffold metadata is valid and source declares matching identity" {
    const allocator = std.testing.allocator;
    const generated = try renderManifest(allocator, "community.inventory");
    defer allocator.free(generated);
    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const parsed = try manifest.parse(arena_state.allocator(), generated);
    try std.testing.expectEqualStrings("community.inventory", parsed.id);
    try std.testing.expectEqualStrings("src/plugin.zig", parsed.runtime_entry);

    const source = try renderSource(allocator, parsed.id);
    defer allocator.free(source);
    try std.testing.expect(std.mem.indexOf(u8, source, "pub const id = \"community.inventory\";") != null);
}

test "plugin listing sorts by identity and keeps invalid entries last" {
    var plugins = [_]LocalPlugin{
        .{ .id = "", .name = "", .version = "", .path = "broken/zengy.plugin.toml", .invalid = "InvalidValue" },
        .{ .id = "z.example", .name = "Z", .version = "1.0.0", .path = "z/zengy.plugin.toml" },
        .{ .id = "a.example", .name = "A", .version = "1.0.0", .path = "a/zengy.plugin.toml" },
    };
    std.mem.sort(LocalPlugin, &plugins, {}, lessThan);
    try std.testing.expectEqualStrings("a.example", plugins[0].id);
    try std.testing.expectEqualStrings("z.example", plugins[1].id);
    try std.testing.expect(plugins[2].invalid != null);
}

test "plugin scaffold validates the identity before writing" {
    try std.testing.expectError(error.InvalidPluginId, scaffold(std.testing.allocator, undefined, "../inventory", "unused-plugin-test-path"));
}

test "plugin scaffold creates metadata and source in a new directory" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const destination = try std.fmt.allocPrint(std.testing.allocator, ".zig-cache/tmp/{s}/inventory-plugin", .{tmp.sub_path});
    defer std.testing.allocator.free(destination);

    try scaffold(std.testing.allocator, std.testing.io, "community.inventory", destination);
    const metadata_path = try std.fs.path.join(std.testing.allocator, &.{ destination, manifest_name });
    defer std.testing.allocator.free(metadata_path);
    const metadata_text = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, metadata_path, std.testing.allocator, .limited(4096));
    defer std.testing.allocator.free(metadata_text);
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const parsed = try manifest.parse(arena_state.allocator(), metadata_text);
    try std.testing.expectEqualStrings("community.inventory", parsed.id);

    const source_path = try std.fs.path.join(std.testing.allocator, &.{ destination, "src", "plugin.zig" });
    defer std.testing.allocator.free(source_path);
    const source = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, source_path, std.testing.allocator, .limited(4096));
    defer std.testing.allocator.free(source);
    try std.testing.expect(std.mem.indexOf(u8, source, "pub const id = \"community.inventory\";") != null);
}
