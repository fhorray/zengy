//! Asset Service Package Tests (`src/assets/tests/assets_tests.zig`).
//!
//! Validates Phase 11 `AssetService`: importer priority resolution, URI caching,
//! hot `reload()` version bumping, and stale `AssetHandle` rejection after unload.

const std = @import("std");
const testing = std.testing;
const engine = @import("engine");
const assets = @import("assets");

test "AssetService importer priority, caching, reload, and stale handle rejection" {
    const TextImporter = struct {
        fn importLow(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{
                .kind = try allocator.dupe(u8, "text/low"),
                .bytes = try allocator.dupe(u8, raw),
            };
        }
        fn importHigh(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            const upper = try allocator.dupe(u8, raw);
            for (upper) |*c| c.* = std.ascii.toUpper(c.*);
            return .{
                .kind = try allocator.dupe(u8, "text/high"),
                .bytes = upper,
            };
        }
    };

    var app = engine.App.init(testing.allocator, .{});
    defer app.deinit();

    try app.registerModule(assets.module());
    try app.initialize();

    const svc = app.resources.get(assets.AssetService).?;
    try svc.registerImporter(.{ .id = "low", .extension = ".txt", .priority = 10, .import_fn = TextImporter.importLow });
    try svc.registerImporter(.{ .id = "high", .extension = ".txt", .priority = 200, .import_fn = TextImporter.importHigh });

    const h1 = try svc.loadFromBytes("project://hello.txt", "hello");
    const h2 = try svc.loadFromBytes("project://hello.txt", "ignored");
    try testing.expectEqual(h1, h2);
    try testing.expectEqualStrings("HELLO", svc.getBytes(h1).?);
    try testing.expectEqual(@as(?u32, 1), svc.getVersion(h1));

    try svc.reload(h1, "world");
    try testing.expectEqualStrings("WORLD", svc.getBytes(h1).?);
    try testing.expectEqual(@as(?u32, 2), svc.getVersion(h1));

    try testing.expect(svc.unload(h1));
    try testing.expect(svc.getBytes(h1) == null);
}

test "AssetService unregisters owned importers cleanly on module unload" {
    const DummyImp = struct {
        fn importFn(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{ .kind = try allocator.dupe(u8, "raw"), .bytes = try allocator.dupe(u8, raw) };
        }
    };

    var app = engine.App.init(testing.allocator, .{});
    defer app.deinit();
    try app.registerModule(assets.module());
    try app.initialize();

    const svc = app.resources.get(assets.AssetService).?;
    try svc.registerImporter(.{
        .id = "plugin.custom",
        .extension = ".custom",
        .owner_id = 777,
        .import_fn = DummyImp.importFn,
    });
    try testing.expect(svc.resolveImporter("project://a.custom") != null);

    try testing.expectEqual(@as(usize, 1), svc.unregisterImportersByOwner(777));
    try testing.expect(svc.resolveImporter("project://a.custom") == null);
}

test "static plugin importer registration is removed during plugin owner cleanup" {
    const PluginImp = struct {
        fn importFn(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{ .kind = try allocator.dupe(u8, "plugin/raw"), .bytes = try allocator.dupe(u8, raw) };
        }
    };
    const ImporterPlugin = struct {
        pub const id = "tests.asset_importer_plugin";
        pub const version = "0.1.0";
        pub const required_capabilities = &.{"engine.assets/1"};

        pub fn build(app: *engine.App) !void {
            try app.registerPluginCleanup(@ptrCast(app), verifyImporterCleanup);
            try assets.registerPluginImporter(app, .{
                .id = "plugin.raw",
                .extension = ".pluginraw",
                .import_fn = PluginImp.importFn,
            });
        }
    };

    var app = engine.App.init(testing.allocator, .{});
    defer app.deinit();
    importer_cleanup_saw_empty = false;
    try app.registerModule(assets.module());
    try app.addPlugin(ImporterPlugin);
    try app.initialize();
    app.shutdown();
    try testing.expect(importer_cleanup_saw_empty);
}

var importer_cleanup_saw_empty = false;

fn verifyImporterCleanup(context: *anyopaque, _: u64) void {
    const app: *engine.App = @ptrCast(@alignCast(context));
    const service = app.resources.get(assets.AssetService) orelse return;
    importer_cleanup_saw_empty = service.importers.items.len == 0;
}

test "AssetService reuses unloaded slots and keeps reloaded bytes alive until collectGarbage" {
    const RawImp = struct {
        fn importFn(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{ .kind = try allocator.dupe(u8, "raw"), .bytes = try allocator.dupe(u8, raw) };
        }
    };

    var app = engine.App.init(testing.allocator, .{});
    defer app.deinit();
    try app.registerModule(assets.module());
    try app.initialize();

    const svc = app.resources.get(assets.AssetService).?;
    try svc.registerImporter(.{ .id = "raw", .extension = ".bin", .import_fn = RawImp.importFn });

    const a = try svc.loadFromBytes("project://a.bin", "v1");
    const borrowed_v1 = svc.getBytes(a).?;
    try svc.reload(a, "v2");
    // Retired v1 slice stays valid until collectGarbage()
    try testing.expectEqualStrings("v1", borrowed_v1);
    try testing.expectEqualStrings("v2", svc.getBytes(a).?);
    svc.collectGarbage();

    try testing.expect(svc.unload(a));
    const b = try svc.loadFromBytes("project://b.bin", "new");
    try testing.expectEqual(a.index, b.index);
    try testing.expect(a.generation != b.generation);
}

test "AssetService survives allocation failures at every point without leaks, double-frees, or lost slots" {
    const RawImp = struct {
        fn importFn(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            const kind = try allocator.dupe(u8, "raw");
            errdefer allocator.free(kind);
            return .{ .kind = kind, .bytes = try allocator.dupe(u8, raw) };
        }
    };

    var fail_index: usize = 0;
    while (fail_index < 64) : (fail_index += 1) {
        var failing = std.testing.FailingAllocator.init(testing.allocator, .{ .fail_index = fail_index });
        var svc = assets.AssetService.init(failing.allocator());
        defer svc.deinit();
        svc.registerImporter(.{ .id = "raw", .extension = ".raw", .import_fn = RawImp.importFn }) catch continue;

        for (0..3) |round| {
            const h = svc.loadFromBytes("project://a.raw", "one") catch continue;
            const before = svc.getBytes(h).?;
            const version_before = svc.getVersion(h).?;
            svc.reload(h, "two") catch {
                // A failed reload must keep the previous payload and version intact.
                try testing.expectEqualStrings(before, svc.getBytes(h).?);
                try testing.expectEqual(version_before, svc.getVersion(h).?);
            };
            if (!svc.unload(h)) {
                // Bookkeeping could not be reserved: asset must remain loaded and valid.
                try testing.expect(svc.getBytes(h) != null);
                _ = svc.unload(h);
            }
            if (round == 1) svc.collectGarbage();
        }
        // No slot may be permanently lost: slots == live + free list.
        var live: usize = 0;
        for (svc.assets.items) |s| {
            if (s.alive) live += 1;
        }
        try testing.expectEqual(svc.assets.items.len, live + svc.free_indices.items.len);
    }
}

test "AssetService dependency graph: cycles rejected, dependents invalidated on reload, shared assets protected" {
    const RawImp = struct {
        fn importFn(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{ .kind = try allocator.dupe(u8, "raw"), .bytes = try allocator.dupe(u8, raw) };
        }
    };
    var svc = assets.AssetService.init(testing.allocator);
    defer svc.deinit();
    try svc.registerImporter(.{ .id = "raw", .extension = ".raw", .import_fn = RawImp.importFn });

    const tex = try svc.loadFromBytes("project://tex.raw", "t");
    const mat = try svc.loadFromBytes("project://mat.raw", "m");
    const mesh = try svc.loadFromBytes("project://mesh.raw", "x");
    try svc.addDependency(mat, tex);
    try svc.addDependency(mesh, mat);
    try svc.addDependency(mesh, mat); // duplicate is a no-op
    try testing.expectEqual(@as(usize, 1), svc.dependenciesOf(mesh).len);

    try testing.expectError(error.DependencyCycle, svc.addDependency(tex, mesh)); // would close a loop
    try testing.expectError(error.DependencyCycle, svc.addDependency(mat, mat));

    const users = try svc.dependentsOf(testing.allocator, tex);
    defer testing.allocator.free(users);
    try testing.expectEqual(@as(usize, 2), users.len); // mat and (transitively) mesh

    const before = svc.getVersion(mesh).?;
    try testing.expectEqual(@as(usize, 2), try svc.reloadAndInvalidate(tex, "t2"));
    try testing.expectEqual(before + 1, svc.getVersion(mesh).?);

    try testing.expect(!svc.unloadIfUnreferenced(tex)); // mat still uses it
    try testing.expect(svc.unloadIfUnreferenced(mesh));
    try testing.expect(svc.unloadIfUnreferenced(mat));
    try testing.expect(svc.unloadIfUnreferenced(tex));
    // A reused slot starts with no stale dependencies.
    const again = try svc.loadFromBytes("project://again.raw", "a");
    try testing.expectEqual(@as(usize, 0), svc.dependenciesOf(again).len);
}

test "async asset import publishes on host and transfers artifact ownership" {
    const TextImporter = struct {
        fn import(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            const out = try allocator.dupe(u8, raw);
            for (out) |*c| c.* = std.ascii.toUpper(c.*);
            return .{ .kind = try allocator.dupe(u8, "text/async"), .bytes = out };
        }
    };
    var service = assets.AssetService.init(testing.allocator);
    defer service.deinit();
    try service.registerImporter(.{ .id = "async", .extension = ".txt", .import_fn = TextImporter.import });
    var pool = try engine.TaskPool.init(testing.allocator, testing.io, .{});
    defer pool.deinit();
    var request = try service.requestImport(&pool, "project://async.txt", "hello");
    defer request.deinit();
    try testing.expectEqual(assets.AssetRequestState.loading, request.state());
    try testing.expectEqual(@as(?assets.AssetHandle, null), try request.complete());
    try testing.expect(try pool.runOne());
    const handle = (try request.complete()).?;
    try testing.expectEqualStrings("HELLO", service.getBytes(handle).?);
    try testing.expectEqual(assets.AssetRequestState.loaded, request.state());
}

test "discarding a completed async import releases its unclaimed artifact" {
    const TextImporter = struct {
        fn import(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{ .kind = try allocator.dupe(u8, "text/discarded"), .bytes = try allocator.dupe(u8, raw) };
        }
    };
    var service = assets.AssetService.init(testing.allocator);
    defer service.deinit();
    try service.registerImporter(.{ .id = "discard", .extension = ".discard", .import_fn = TextImporter.import });
    var pool = try engine.TaskPool.init(testing.allocator, testing.io, .{});
    defer pool.deinit();
    var request = try service.requestImport(&pool, "project://discard.discard", "owned bytes");
    try testing.expectError(error.AssetImportAlreadyPending, service.requestImport(&pool, "project://discard.discard", "duplicate"));
    try testing.expect(try pool.runOne());
    request.deinit();
    var retry = try service.requestImport(&pool, "project://discard.discard", "retry");
    retry.deinit();
}

test "completed old request cannot clear a newer pending import for the same URI" {
    const Importer = struct {
        fn import(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            if (std.mem.eql(u8, raw, "bad")) return error.InvalidSource;
            return .{ .kind = try allocator.dupe(u8, "test"), .bytes = try allocator.dupe(u8, raw) };
        }
    };
    var service = assets.AssetService.init(testing.allocator);
    defer service.deinit();
    try service.registerImporter(.{ .id = "generation", .extension = ".gen", .import_fn = Importer.import });
    var pool = try engine.TaskPool.init(testing.allocator, testing.io, .{});
    defer pool.deinit();

    var old = try service.requestImport(&pool, "project://same.gen", "bad");
    try testing.expect(try pool.runOne());
    try testing.expectError(error.InvalidSource, old.complete());
    var newer = try service.requestImport(&pool, "project://same.gen", "good");
    old.deinit();
    try testing.expectError(error.AssetImportAlreadyPending, service.requestImport(&pool, "project://same.gen", "third"));
    newer.deinit();
}

var owned_import_calls: u32 = 0;

test "unregistering an importer waits for its owned tasks before callback unload" {
    const OwnedImporter = struct {
        fn import(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            owned_import_calls += 1;
            return .{ .kind = try allocator.dupe(u8, "owned"), .bytes = try allocator.dupe(u8, raw) };
        }
    };
    owned_import_calls = 0;
    var service = assets.AssetService.init(testing.allocator);
    defer service.deinit();
    try service.registerImporter(.{ .id = "owned", .extension = ".owned", .owner_id = 889, .import_fn = OwnedImporter.import });
    var pool = try engine.TaskPool.init(testing.allocator, testing.io, .{});
    defer pool.deinit();
    var request = try service.requestImport(&pool, "project://task.owned", "data");
    try testing.expectEqual(@as(usize, 1), service.unregisterImportersByOwner(889));
    try testing.expectEqual(@as(u32, 0), owned_import_calls);
    try testing.expectError(error.Canceled, request.complete());
    request.deinit();
}

test "finished owner imports release their TaskPool reference before pool destruction" {
    const Importer = struct {
        fn import(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{ .kind = try allocator.dupe(u8, "owner"), .bytes = try allocator.dupe(u8, raw) };
        }
    };
    var service = assets.AssetService.init(testing.allocator);
    defer service.deinit();
    try service.registerImporter(.{ .id = "owner-lifetime", .extension = ".own", .owner_id = 811, .import_fn = Importer.import });
    var pool = try engine.TaskPool.init(testing.allocator, testing.io, .{});
    var request = try service.requestImport(&pool, "project://done.own", "payload");
    try testing.expect(try pool.runOne());
    _ = try request.complete();
    request.deinit();
    pool.deinit();

    try testing.expectEqual(@as(usize, 1), service.unregisterImportersByOwner(811));
}

test "completed owner imports recycle TaskPool groups" {
    const Importer = struct {
        fn import(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{ .kind = try allocator.dupe(u8, "owner-reuse"), .bytes = try allocator.dupe(u8, raw) };
        }
    };
    var service = assets.AssetService.init(testing.allocator);
    defer service.deinit();
    try service.registerImporter(.{ .id = "owner-reuse", .extension = ".reuse", .owner_id = 813, .import_fn = Importer.import });
    var pool = try engine.TaskPool.init(testing.allocator, testing.io, .{});
    defer pool.deinit();

    for (0..1000) |index| {
        var uri_buffer: [64]u8 = undefined;
        const uri = try std.fmt.bufPrint(&uri_buffer, "project://{d}.reuse", .{index});
        var request = try service.requestImport(&pool, uri, "payload");
        try testing.expect(try pool.runOne());
        _ = try request.complete();
        request.deinit();
    }

    try testing.expectEqual(@as(usize, 1), pool.group_slots.items.len);
    try testing.expectEqual(@as(usize, 1), pool.free_group_slots.items.len);
}

test "owner task group allocation failure recycles the created group" {
    const Importer = struct {
        fn import(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{ .kind = try allocator.dupe(u8, "owner-oom"), .bytes = try allocator.dupe(u8, raw) };
        }
    };
    var failing = testing.FailingAllocator.init(testing.allocator, .{});
    var service = assets.AssetService.init(failing.allocator());
    defer service.deinit();
    try service.registerImporter(.{ .id = "owner-oom", .extension = ".oom", .owner_id = 814, .import_fn = Importer.import });
    var pool = try engine.TaskPool.init(testing.allocator, testing.io, .{});
    defer pool.deinit();

    failing.fail_index = failing.alloc_index;
    try testing.expectError(error.OutOfMemory, service.requestImport(&pool, "project://failure.oom", "payload"));
    try testing.expectEqual(@as(usize, 1), pool.group_slots.items.len);
    try testing.expectEqual(@as(usize, 1), pool.free_group_slots.items.len);

    failing.fail_index = std.math.maxInt(usize);
    var request = try service.requestImport(&pool, "project://recovered.oom", "payload");
    try testing.expect(try pool.runOne());
    _ = try request.complete();
    request.deinit();
    try testing.expectEqual(@as(usize, 1), pool.group_slots.items.len);
}

test "old asset requests cannot release a re-registered owner's task group" {
    const Importer = struct {
        fn import(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            owned_import_calls += 1;
            return .{ .kind = try allocator.dupe(u8, "owner-reload"), .bytes = try allocator.dupe(u8, raw) };
        }
    };
    owned_import_calls = 0;
    var service = assets.AssetService.init(testing.allocator);
    defer service.deinit();
    const descriptor = assets.ImporterDescriptor{
        .id = "owner-reload",
        .extension = ".reload",
        .owner_id = 812,
        .import_fn = Importer.import,
    };
    try service.registerImporter(descriptor);
    var pool = try engine.TaskPool.init(testing.allocator, testing.io, .{});
    defer pool.deinit();

    var old = try service.requestImport(&pool, "project://old.reload", "old");
    try testing.expectEqual(@as(usize, 1), service.unregisterImportersByOwner(812));
    try service.registerImporter(descriptor);
    var current = try service.requestImport(&pool, "project://current.reload", "current");
    old.deinit();

    try testing.expectEqual(@as(usize, 1), service.unregisterImportersByOwner(812));
    try testing.expectError(error.Canceled, current.complete());
    try testing.expectEqual(@as(u32, 0), owned_import_calls);
    current.deinit();
}

test "typed asset payloads decode once and refresh atomically on reload" {
    const NumberImporter = struct {
        fn import(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{ .kind = try allocator.dupe(u8, "number"), .bytes = try allocator.dupe(u8, raw) };
        }
        fn decode(_: std.mem.Allocator, bytes: []const u8) !u32 {
            return try std.fmt.parseInt(u32, bytes, 10);
        }
        fn destroy(_: std.mem.Allocator, _: *u32) void {}
    };
    var service = assets.AssetService.init(testing.allocator);
    defer service.deinit();
    try service.registerImporter(.{ .id = "number", .extension = ".num", .import_fn = NumberImporter.import });
    const typed = try service.loadTypedFromBytes(u32, "project://count.num", "7", NumberImporter.decode, NumberImporter.destroy);
    try testing.expectEqual(@as(u32, 7), typed.get(&service).?.*);
    try service.reload(typed.raw, "42");
    try testing.expectEqual(@as(u32, 42), typed.get(&service).?.*);
    service.collectGarbage();
    try testing.expectEqual(@as(u32, 42), typed.get(&service).?.*);
}

test "AssetUri.parse handles schemes, default scheme, fragments, and invalid URIs" {
    const full = try assets.AssetUri.parse("project://models/hero.gltf#Mesh0");
    try testing.expectEqualStrings("project", full.scheme);
    try testing.expectEqualStrings("models/hero.gltf", full.path);
    try testing.expectEqualStrings("Mesh0", full.label.?);

    const mem = try assets.AssetUri.parse("memory://textures/albedo.png");
    try testing.expectEqualStrings("memory", mem.scheme);
    try testing.expectEqualStrings("textures/albedo.png", mem.path);
    try testing.expect(mem.label == null);

    const defaulted = try assets.AssetUri.parse("shaders/pbr.wgsl#Vert");
    try testing.expectEqualStrings("project", defaulted.scheme);
    try testing.expectEqualStrings("shaders/pbr.wgsl", defaulted.path);
    try testing.expectEqualStrings("Vert", defaulted.label.?);

    try testing.expectError(error.InvalidAssetUri, assets.AssetUri.parse(""));
    try testing.expectError(error.InvalidAssetUri, assets.AssetUri.parse("://a"));
    try testing.expectError(error.InvalidAssetUri, assets.AssetUri.parse("project://"));
    try testing.expectError(error.InvalidAssetUri, assets.AssetUri.parse("project://#Mesh0"));
    try testing.expectError(error.InvalidAssetUri, assets.AssetUri.parse("project://hero.gltf#"));
}

test "MemoryAssetSource, FilesystemAssetSource path traversal rejection, and source owner cleanup" {
    // Path normalization & traversal rejection
    try testing.expectError(error.PathTraversalRejected, assets.FilesystemAssetSource.normalizeRelativePath(testing.allocator, "../secret.txt"));
    try testing.expectError(error.PathTraversalRejected, assets.FilesystemAssetSource.normalizeRelativePath(testing.allocator, "a/../../secret.txt"));
    try testing.expectError(error.PathTraversalRejected, assets.FilesystemAssetSource.normalizeRelativePath(testing.allocator, "/etc/passwd"));
    try testing.expectError(error.PathTraversalRejected, assets.FilesystemAssetSource.normalizeRelativePath(testing.allocator, "C:\\secret.txt"));

    const clean = try assets.FilesystemAssetSource.normalizeRelativePath(testing.allocator, "models/./hero//mesh.bin");
    defer testing.allocator.free(clean);
    try testing.expectEqualStrings("models/hero/mesh.bin", clean);

    // FilesystemAssetSource real file read + mtime + exists via std.testing.io
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    try tmp_dir.dir.writeFile(testing.io, .{ .sub_path = "hello.txt", .data = "fs-content" });

    var tmp_path_buf: [std.fs.max_path_bytes]u8 = undefined;
    const tmp_path_len = try tmp_dir.dir.realPath(testing.io, &tmp_path_buf);
    var fs_src = try assets.FilesystemAssetSource.init(testing.allocator, testing.io, tmp_path_buf[0..tmp_path_len]);
    defer fs_src.deinit();

    const fs_desc = fs_src.descriptor("fs", "project", 100, 0);
    try testing.expect(fs_desc.vtable.exists.?(fs_desc.context, "hello.txt"));
    try testing.expect(!fs_desc.vtable.exists.?(fs_desc.context, "../escape.txt"));
    try testing.expect(fs_desc.vtable.last_modified.?(fs_desc.context, "hello.txt") != null);
    const fs_bytes = try fs_desc.vtable.read(fs_desc.context, testing.allocator, "hello.txt");
    defer testing.allocator.free(fs_bytes);
    try testing.expectEqualStrings("fs-content", fs_bytes);

    // MemoryAssetSource + priority + owner cleanup
    var mem_src = assets.MemoryAssetSource.init(testing.allocator);
    defer mem_src.deinit();
    try mem_src.put("cfg.json", "{}");

    var svc = assets.AssetService.init(testing.allocator);
    defer svc.deinit();
    try svc.registerSource(mem_src.descriptor("mem-low", "memory", 10, 501));
    try svc.registerSource(mem_src.descriptor("mem-high", "memory", 200, 502));
    try testing.expectEqualStrings("mem-high", svc.resolveSource("memory").?.id);
    try testing.expectEqual(@as(usize, 1), svc.unregisterSourcesByOwner(502));
    try testing.expectEqualStrings("mem-low", svc.resolveSource("memory").?.id);
    try testing.expectEqual(@as(usize, 1), svc.unregisterSourcesByOwner(501));
    try testing.expect(svc.resolveSource("memory") == null);
}

test "AssetLoaderVTable, sub-assets, relative dependencies, ImportSettings, diagnostics, and rollback" {
    const MaterialData = struct {
        scale: u32,
    };
    const ImportSettings = struct {
        scale: u32,
    };
    const GltfLoader = struct {
        fn load(ctx: *assets.AssetLoadContext, source: []const u8) !void {
            if (std.mem.eql(u8, source, "fail-after-stage")) {
                _ = try ctx.addSubAsset("TempMesh", "mesh/raw", "temp");
                try ctx.addDiagnostic(.err, "simulated parse error");
                return error.SimulatedLoaderFailure;
            }

            const dep_uri = try ctx.resolveRelativeUri(ctx.temp_allocator, "textures/albedo.raw");
            _ = try ctx.loadDependency(dep_uri);

            _ = try ctx.addSubAsset("Mesh0", "mesh/raw", "vertex-data");
            const settings = ctx.getImportSettings(ImportSettings);
            const scale: u32 = if (settings) |s| s.scale else 1;
            _ = try ctx.addTypedSubAssetValue(MaterialData, "Material0", "material/typed", .{ .scale = scale * 2 });
            try ctx.setPrimaryTyped(MaterialData, "scene/gltf", .{ .scale = scale });
            try ctx.addDiagnostic(.info, "loaded gltf");
        }
    };
    const RawTexImporter = struct {
        fn importFn(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{ .kind = try allocator.dupe(u8, "tex/raw"), .bytes = try allocator.dupe(u8, raw) };
        }
    };

    var mem_src = assets.MemoryAssetSource.init(testing.allocator);
    defer mem_src.deinit();
    try mem_src.put("models/textures/albedo.raw", "rgba");
    try mem_src.put("models/hero.gltf", "gltf-ok");
    try mem_src.put("models/broken.gltf", "fail-after-stage");

    var svc = assets.AssetService.init(testing.allocator);
    defer svc.deinit();
    try svc.registerSource(mem_src.descriptor("mem", "memory", 100, 0));
    try svc.registerImporter(.{ .id = "raw", .extension = ".raw", .import_fn = RawTexImporter.importFn });
    const loader_vtable = assets.AssetLoaderVTable{ .load = GltfLoader.load };
    try svc.registerLoader(.{ .id = "gltf", .extension = ".gltf", .vtable = &loader_vtable });

    // Transactional rollback on failure: staged #TempMesh must not remain in service
    try testing.expectError(error.SimulatedLoaderFailure, svc.loadUri("memory://models/broken.gltf"));
    try testing.expect(!svc.uri_to_index.contains("memory://models/broken.gltf#TempMesh"));
    try testing.expect(!svc.uri_to_index.contains("memory://models/broken.gltf"));

    // Load with ImportSettings
    const typed_scene = try svc.loadWithSettings(MaterialData, "memory://models/hero.gltf", ImportSettings{ .scale = 5 });
    try testing.expectEqual(@as(u32, 5), typed_scene.get(&svc).?.scale);
    try testing.expect(svc.isLoadedWithDependencies(typed_scene.raw));
    try testing.expectEqual(assets.AssetLoadState.ready, svc.getLoadState(typed_scene.raw).?);
    try testing.expectEqual(assets.GpuResidencyState.cpu_only, svc.getGpuState(typed_scene.raw).?);
    try testing.expect(svc.setGpuState(typed_scene.raw, .gpu_ready));
    try testing.expectEqual(assets.GpuResidencyState.gpu_ready, svc.getGpuState(typed_scene.raw).?);
    try testing.expectEqual(@as(usize, 1), svc.getDiagnostics(typed_scene.raw).len);
    try testing.expectEqualStrings("loaded gltf", svc.getDiagnostics(typed_scene.raw)[0].message);

    // Sub-assets via parent handle & via #label URI
    const mesh_sub = svc.getSubAsset(typed_scene.raw, "Mesh0").?;
    try testing.expectEqualStrings("vertex-data", svc.getBytes(mesh_sub).?);
    const mesh_by_uri = try svc.loadUri("memory://models/hero.gltf#Mesh0");
    try testing.expectEqual(mesh_sub, mesh_by_uri);

    const mat_sub = svc.getSubAssetTyped(MaterialData, typed_scene.raw, "Material0").?;
    try testing.expectEqual(@as(u32, 10), mat_sub.get(&svc).?.scale);
}

test "retain/release refCount protects assets in unloadIfUnreferenced" {
    const RawImp = struct {
        fn importFn(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{ .kind = try allocator.dupe(u8, "raw"), .bytes = try allocator.dupe(u8, raw) };
        }
    };
    var svc = assets.AssetService.init(testing.allocator);
    defer svc.deinit();
    try svc.registerImporter(.{ .id = "raw", .extension = ".raw", .import_fn = RawImp.importFn });

    const h = try svc.loadFromBytes("project://retained.raw", "data");
    try testing.expectEqual(@as(u32, 0), svc.refCount(h));
    try svc.retain(h);
    try svc.retain(h);
    try testing.expectEqual(@as(u32, 2), svc.refCount(h));
    try testing.expect(!svc.unloadIfUnreferenced(h));

    svc.release(h);
    try testing.expectEqual(@as(u32, 1), svc.refCount(h));
    try testing.expect(!svc.unloadIfUnreferenced(h));

    svc.release(h);
    try testing.expectEqual(@as(u32, 0), svc.refCount(h));
    try testing.expect(svc.unloadIfUnreferenced(h));
}

test "AssetEvent lifecycle and EventBus forwarding + hot reload polling" {
    const TextImp = struct {
        fn importFn(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            if (std.mem.eql(u8, raw, "BAD")) return error.InvalidText;
            return .{ .kind = try allocator.dupe(u8, "text"), .bytes = try allocator.dupe(u8, raw) };
        }
    };

    var app = engine.App.init(testing.allocator, .{});
    defer app.deinit();
    try app.registerModule(assets.module());
    try app.initialize();

    var bus_events_received: usize = 0;
    const BusCounter = struct {
        fn onEvent(user_data: ?*anyopaque, env: engine.EventEnvelope) void {
            _ = env;
            const ptr: *usize = @ptrCast(@alignCast(user_data.?));
            ptr.* += 1;
        }
    };
    _ = try app.events.subscribe(999, "assets.event", BusCounter.onEvent, &bus_events_received);

    var mem_src = assets.MemoryAssetSource.init(testing.allocator);
    defer mem_src.deinit();
    try mem_src.put("shader.wgsl", "v1");
    try mem_src.put("mat.json", "mat-v1");

    const svc = app.resources.get(assets.AssetService).?;
    try svc.registerSource(mem_src.descriptor("mem", "memory", 100, 0));
    try svc.registerImporter(.{ .id = "wgsl", .extension = ".wgsl", .import_fn = TextImp.importFn });
    try svc.registerImporter(.{ .id = "json", .extension = ".json", .import_fn = TextImp.importFn });

    const shader = try svc.loadUri("memory://shader.wgsl");
    const mat = try svc.loadUri("memory://mat.json");
    try svc.addDependency(mat, shader);

    var drained: std.ArrayList(assets.AssetEvent) = .empty;
    defer drained.deinit(testing.allocator);
    try svc.drainEvents(&drained);
    try testing.expect(drained.items.len >= 2);
    try testing.expectEqual(assets.AssetEventKind.added, drained.items[0].kind);
    drained.clearRetainingCapacity();

    // Failed hot reload preserves v1 and emits .failed
    try mem_src.put("shader.wgsl", "BAD");
    try testing.expectEqual(@as(usize, 0), try svc.pollHotReload());
    try testing.expectEqualStrings("v1", svc.getBytes(shader).?);
    try testing.expectEqual(@as(?u32, 1), svc.getVersion(shader));

    try svc.drainEvents(&drained);
    try testing.expectEqual(@as(usize, 1), drained.items.len);
    try testing.expectEqual(assets.AssetEventKind.failed, drained.items[0].kind);
    try testing.expectEqualStrings("InvalidText", drained.items[0].error_name.?);
    drained.clearRetainingCapacity();

    // Successful hot reload bumps shader + invalidates mat
    try mem_src.put("shader.wgsl", "v2");
    try testing.expectEqual(@as(usize, 1), try svc.pollHotReload());
    try testing.expectEqualStrings("v2", svc.getBytes(shader).?);
    try testing.expectEqual(@as(?u32, 2), svc.getVersion(shader));
    try testing.expectEqual(@as(?u32, 2), svc.getVersion(mat));

    try svc.drainEvents(&drained);
    try testing.expectEqual(@as(usize, 2), drained.items.len);
    try testing.expectEqual(assets.AssetEventKind.modified, drained.items[0].kind);
    try testing.expectEqual(assets.AssetEventKind.invalidated, drained.items[1].kind);

    try testing.expect(svc.unload(mat));
    try testing.expect(svc.unload(shader));
    _ = app.events.drain();
    try testing.expect(bus_events_received >= 5);
}

test "AssetProcessor and CookedAsset ZAST round-trip and CRC-32 corruption rejection" {
    const RawImp = struct {
        fn importFn(allocator: std.mem.Allocator, _: []const u8, raw: []const u8) !assets.AssetArtifact {
            return .{ .kind = try allocator.dupe(u8, "raw/mesh"), .bytes = try allocator.dupe(u8, raw) };
        }
    };
    const UpperProc = struct {
        fn process(_: *anyopaque, allocator: std.mem.Allocator, _: []const u8, input: []const u8) !assets.AssetArtifact {
            const out = try allocator.dupe(u8, input);
            for (out) |*c| c.* = std.ascii.toUpper(c.*);
            return .{ .kind = try allocator.dupe(u8, "cooked/mesh"), .bytes = out };
        }
    };

    var svc = assets.AssetService.init(testing.allocator);
    defer svc.deinit();
    try svc.registerImporter(.{ .id = "raw", .extension = ".raw", .import_fn = RawImp.importFn });
    const proc_vtable = assets.AssetProcessorVTable{ .process = UpperProc.process };
    try svc.registerProcessor(.{ .id = "upper", .target_kind = "raw/mesh", .vtable = &proc_vtable });

    const dep = try svc.loadFromBytes("project://dep.raw", "tex");
    const mesh = try svc.loadFromBytes("project://mesh.raw", "verts");
    try svc.addDependency(mesh, dep);

    const cooked_bytes = try svc.cookAsset(testing.allocator, mesh);
    defer testing.allocator.free(cooked_bytes);

    // Corrupt a byte and verify CRC-32 rejection
    const corrupted = try testing.allocator.dupe(u8, cooked_bytes);
    defer testing.allocator.free(corrupted);
    corrupted[corrupted.len - 5] ^= 0xFF;
    try testing.expectError(error.CookedAssetCorrupted, assets.CookedAsset.loadCooked(testing.allocator, corrupted));

    // Bad magic & truncated
    corrupted[0] = 'X';
    try testing.expectError(error.InvalidCookedMagic, assets.CookedAsset.loadCooked(testing.allocator, corrupted));
    try testing.expectError(error.InvalidCookedAsset, assets.CookedAsset.loadCooked(testing.allocator, cooked_bytes[0..8]));

    // Valid round-trip loadCookedBytes without needing an importer
    var svc2 = assets.AssetService.init(testing.allocator);
    defer svc2.deinit();
    const dep2 = try svc2.commitImportedArtifact("project://dep.raw", .{
        .kind = try testing.allocator.dupe(u8, "raw/mesh"),
        .bytes = try testing.allocator.dupe(u8, "tex"),
    }, 1);
    const loaded_cooked = try svc2.loadCookedBytes("project://cooked_mesh.zast", cooked_bytes);
    try testing.expectEqualStrings("VERTS", svc2.getBytes(loaded_cooked).?);
    try testing.expect(svc2.dependsOn(loaded_cooked, dep2));
}

test "async requestLoad with AssetLoaderVTable runs I/O on TaskPool and commits on host" {
    const Loader = struct {
        fn load(ctx: *assets.AssetLoadContext, source: []const u8) !void {
            try ctx.setPrimaryBytes("async/loader", source);
        }
    };
    var mem_src = assets.MemoryAssetSource.init(testing.allocator);
    defer mem_src.deinit();
    try mem_src.put("async_scene.scn", "scene-bytes");

    var svc = assets.AssetService.init(testing.allocator);
    defer svc.deinit();
    try svc.registerSource(mem_src.descriptor("mem", "memory", 100, 0));
    const vtable = assets.AssetLoaderVTable{ .load = Loader.load };
    try svc.registerLoader(.{ .id = "scn", .extension = ".scn", .vtable = &vtable });

    var pool = try engine.TaskPool.init(testing.allocator, testing.io, .{});
    defer pool.deinit();

    var req = try svc.requestLoad(&pool, "memory://async_scene.scn");
    defer req.deinit();
    try testing.expect(try pool.runOne());
    const h = (try req.complete()).?;
    try testing.expectEqualStrings("scene-bytes", svc.getBytes(h).?);
}
