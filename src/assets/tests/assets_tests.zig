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
