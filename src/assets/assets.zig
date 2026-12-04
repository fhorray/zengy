//! Optional Asset Management & Importer Package (`official.assets`).
//!
//! Provides `AssetService` (`engine.assets/1`) as an optional `engine.Module`
//! without adding any asset-format or filesystem coupling to `src/core/`.
//!
//! Features:
//! - URI-based asset resolution (`project://`, `engine://`, `memory://`, `#Label` sub-assets).
//! - Pluggable `AssetSourceVTable`, `AssetLoaderVTable`, `ImporterDescriptor`, and `AssetProcessorVTable`.
//! - Generational `AssetHandle` with explicit `retain`/`release` ownership and dependency graph.
//! - Lifecycle events (`AssetEvent` + `EventBus` `"assets.event"`), hot-reload polling, and `"ZAST"` cooking.

const std = @import("std");
const engine = @import("engine");

pub const types = @import("types.zig");
pub const sources = @import("sources.zig");
pub const loader = @import("loader.zig");
pub const events = @import("events.zig");
pub const processor = @import("processor.zig");

pub const AssetHandle = types.AssetHandle;
pub const AssetArtifact = types.AssetArtifact;
pub const TypedAssetHandle = types.TypedAssetHandle;

pub const AssetUri = sources.AssetUri;
pub const AssetSourceVTable = sources.AssetSourceVTable;
pub const AssetSourceDescriptor = sources.AssetSourceDescriptor;
pub const MemoryAssetSource = sources.MemoryAssetSource;
pub const FilesystemAssetSource = sources.FilesystemAssetSource;

pub const AssetDiagnostic = loader.AssetDiagnostic;
pub const AssetLoaderVTable = loader.AssetLoaderVTable;
pub const AssetLoaderDescriptor = loader.AssetLoaderDescriptor;
pub const AssetLoadContext = loader.AssetLoadContext;

pub const AssetEventKind = events.AssetEventKind;
pub const AssetEvent = events.AssetEvent;

pub const AssetProcessorVTable = processor.AssetProcessorVTable;
pub const AssetProcessorDescriptor = processor.AssetProcessorDescriptor;
pub const CookedAsset = processor.CookedAsset;

/// Owner ID used when registering asset services and default importers.
pub const MODULE_OWNER_ID: u64 = 2006;

/// Callback signature implemented by asset format importers.
pub const ImportFn = *const fn (allocator: std.mem.Allocator, uri: []const u8, raw_source: []const u8) anyerror!AssetArtifact;

/// Importer plugin contract registered by official or community asset packages.
pub const ImporterDescriptor = struct {
    id: []const u8,
    extension: []const u8,
    priority: u32 = 100,
    owner_id: u64 = 0,
    import_fn: ImportFn,
};

/// Lifecycle state of an asynchronous importer or loader request.
pub const AssetRequestState = enum { loading, ready, loaded, failed, cancelled };

/// Load lifecycle state of an asset slot.
pub const AssetLoadState = enum {
    requested,
    loading,
    importing,
    waiting_dependencies,
    ready,
    failed,
    cancelled,
};

/// GPU residency state of an asset slot (distinguishes CPU-loaded from GPU-prepared).
pub const GpuResidencyState = enum {
    cpu_only,
    uploading,
    gpu_ready,
    gpu_failed,
};

const AsyncImportContext = struct {
    allocator: std.mem.Allocator,
    uri: []u8,
    source: []u8,
    import_fn: ImportFn,

    fn deinit(_: std.mem.Allocator, self: *AsyncImportContext) void {
        self.allocator.free(self.uri);
        self.allocator.free(self.source);
    }
};

fn runAsyncImport(ctx: AsyncImportContext, token: engine.CancellationToken, _: std.Io) anyerror!AssetArtifact {
    if (token.isCancelled()) return error.Canceled;
    var artifact = try ctx.import_fn(ctx.allocator, ctx.uri, ctx.source);
    artifact.owner = ctx.allocator;
    return artifact;
}

const AsyncSourceReadContext = struct {
    allocator: std.mem.Allocator,
    path: []u8,
    read_fn: *const fn (ctx: *anyopaque, allocator: std.mem.Allocator, path: []const u8) anyerror![]u8,
    source_ctx: *anyopaque,

    fn deinit(_: std.mem.Allocator, self: *AsyncSourceReadContext) void {
        self.allocator.free(self.path);
    }
};

fn runAsyncSourceRead(ctx: AsyncSourceReadContext, token: engine.CancellationToken, _: std.Io) anyerror!AssetArtifact {
    if (token.isCancelled()) return error.Canceled;
    const bytes = try ctx.read_fn(ctx.source_ctx, ctx.allocator, ctx.path);
    errdefer ctx.allocator.free(bytes);
    const kind = try ctx.allocator.dupe(u8, "");
    return .{
        .kind = kind,
        .bytes = bytes,
        .owner = ctx.allocator,
    };
}

fn destroyAsyncArtifact(pool_allocator: std.mem.Allocator, artifact: *AssetArtifact) void {
    const allocator = artifact.owner orelse pool_allocator;
    allocator.free(artifact.kind);
    allocator.free(artifact.bytes);
    artifact.* = undefined;
}

const RequestMode = enum { importer_artifact, loader_raw_source };

/// Import or load request whose output can be polled and committed on the caller thread.
pub const AssetRequest = struct {
    allocator: std.mem.Allocator,
    service: *AssetService,
    uri: []u8,
    source_hash: u64,
    task: engine.TaskHandle(AssetArtifact),
    state_cache: ?AssetRequestState = null,
    result_handle: ?AssetHandle = null,
    pending_token: u64,
    owner_identity: ?OwnerTaskIdentity = null,
    pending_owned: bool = true,
    mode: RequestMode = .importer_artifact,

    /// Returns the request state without waiting for worker completion.
    pub fn state(self: *const AssetRequest) AssetRequestState {
        if (self.state_cache) |cached_state| return cached_state;
        return switch (self.task.state()) {
            .queued, .running => .loading,
            .succeeded, .taken => .ready,
            .failed => .failed,
            .cancelled => .cancelled,
        };
    }

    /// Requests cooperative cancellation from the worker task.
    pub fn cancel(self: *AssetRequest) bool {
        if (self.state_cache != null) return false;
        return self.task.cancel();
    }

    /// Commits a finished import or load into the asset cache; null means it is still loading.
    pub fn complete(self: *AssetRequest) !?AssetHandle {
        if (self.state_cache) |cached_state| {
            if (cached_state == .loaded) return self.result_handle;
            return error.RequestAlreadyCompleted;
        }
        const task_state = self.task.state();
        if (task_state == .queued or task_state == .running) return null;
        defer self.finishPending();
        const artifact = self.task.take() catch |err| {
            self.state_cache = if (task_state == .cancelled) .cancelled else .failed;
            try self.task.deinit();
            return err;
        };

        const handle = switch (self.mode) {
            .importer_artifact => self.service.commitImportedArtifact(self.uri, artifact, self.source_hash) catch |err| {
                self.state_cache = .failed;
                try self.task.deinit();
                return err;
            },
            .loader_raw_source => blk: {
                var owned_artifact = artifact;
                defer freeArtifact(self.allocator, &owned_artifact);
                break :blk self.service.loadWithLoaderFromBytes(self.uri, owned_artifact.bytes, null, null, 0, null) catch |err| {
                    self.state_cache = .failed;
                    try self.task.deinit();
                    return err;
                };
            },
        };
        try self.task.deinit();
        self.result_handle = handle;
        self.state_cache = .loaded;
        return handle;
    }

    /// Cancels and joins unfinished work, then releases the handle and copied URI.
    pub fn deinit(self: *AssetRequest) void {
        if (self.state_cache == null) {
            const current = self.task.state();
            if (current == .queued or current == .running) _ = self.task.cancel();
            self.task.wait() catch {};
            // Leave an unclaimed successful artifact in the task outcome. TaskHandle.deinit()
            // invokes result_deinit for it; calling take() here would transfer ownership and
            // immediately discard the buffers without releasing them.
            self.task.deinit() catch {};
        }
        self.finishPending();
        self.allocator.free(self.uri);
        self.* = undefined;
    }

    fn finishPending(self: *AssetRequest) void {
        if (!self.pending_owned) return;
        self.service.finishImport(self.uri, self.pending_token);
        if (self.owner_identity) |identity| self.service.releaseOwnerTask(identity);
        self.pending_owned = false;
    }
};

fn freeArtifact(fallback: std.mem.Allocator, artifact: *AssetArtifact) void {
    const allocator = artifact.owner orelse fallback;
    allocator.free(@constCast(artifact.kind));
    allocator.free(artifact.bytes);
    artifact.* = undefined;
}

const AssetSlot = struct {
    uri: []const u8,
    kind: []const u8,
    bytes: []u8,
    content_hash: u64,
    version: u32,
    generation: u32,
    alive: bool,
    load_state: AssetLoadState = .ready,
    gpu_state: GpuResidencyState = .cpu_only,
    ref_count: u32 = 0,
    source_last_modified: ?i128 = null,
    /// Assets this one was built from (e.g. a material's textures); see `addDependency`.
    dependencies: std.ArrayList(AssetHandle) = .empty,
    sub_assets: std.ArrayList(AssetHandle) = .empty,
    diagnostics: std.ArrayList(AssetDiagnostic) = .empty,
    typed_value: ?*anyopaque = null,
    typed_type_id: u64 = 0,
    typed_name: ?[]const u8 = null,
    typed_decode: ?*const fn (std.mem.Allocator, []const u8) anyerror!*anyopaque = null,
    typed_destroy: ?*const fn (std.mem.Allocator, *anyopaque) void = null,
};

const RetiredTyped = struct { value: *anyopaque, destroy: *const fn (std.mem.Allocator, *anyopaque) void };
const OwnerTaskIdentity = struct {
    owner_id: u64,
    group: engine.TaskGroup,
    generation: u64,
};
const OwnerTaskGroup = struct {
    pool: *engine.TaskPool,
    group: engine.TaskGroup,
    generation: u64,
    active_requests: usize = 0,
};

/// Optional asset registry, source/loader/importer/processor resolver, and artifact cache.
pub const AssetService = struct {
    allocator: std.mem.Allocator,
    importers: std.ArrayList(ImporterDescriptor),
    source_registry: sources.SourceRegistry,
    loader_registry: loader.LoaderRegistry,
    processor_registry: processor.ProcessorRegistry,
    event_queue: events.EventQueue,
    event_bus: ?*engine.EventBus = null,
    assets: std.ArrayList(AssetSlot),
    free_indices: std.ArrayList(u32),
    retired_allocs: std.ArrayList([]u8),
    retired_typed: std.ArrayList(RetiredTyped) = .empty,
    uri_to_index: std.StringHashMapUnmanaged(u32),
    pending_imports: std.StringHashMapUnmanaged(u64),
    next_request_token: u64 = 1,
    next_owner_generation: u64 = 1,
    owner_task_groups: std.AutoHashMapUnmanaged(u64, OwnerTaskGroup),

    pub fn init(allocator: std.mem.Allocator) AssetService {
        return .{
            .allocator = allocator,
            .importers = .empty,
            .source_registry = sources.SourceRegistry.init(allocator),
            .loader_registry = loader.LoaderRegistry.init(allocator),
            .processor_registry = processor.ProcessorRegistry.init(allocator),
            .event_queue = events.EventQueue.init(allocator),
            .assets = .empty,
            .free_indices = .empty,
            .retired_allocs = .empty,
            .uri_to_index = .empty,
            .pending_imports = .empty,
            .owner_task_groups = .empty,
        };
    }

    /// Binds an `engine.EventBus` so asset lifecycle transitions are also posted as `"assets.event"`.
    pub fn bindEventBus(self: *AssetService, bus: *engine.EventBus) void {
        self.event_bus = bus;
    }

    /// Drains queued `AssetEvent`s into `out`. String slices remain valid until `collectGarbage()` or `deinit()`.
    pub fn drainEvents(self: *AssetService, out: *std.ArrayList(AssetEvent)) !void {
        try self.event_queue.drain(&self.retired_allocs, out);
    }

    /// Clears all queued `AssetEvent`s immediately.
    pub fn clearEvents(self: *AssetService) void {
        self.event_queue.clear();
    }

    pub fn collectGarbage(self: *AssetService) void {
        for (self.retired_allocs.items) |buf| {
            self.allocator.free(buf);
        }
        self.retired_allocs.clearRetainingCapacity();
        for (self.retired_typed.items) |entry| entry.destroy(self.allocator, entry.value);
        self.retired_typed.clearRetainingCapacity();
    }

    /// Releases assets and owner task groups after all `AssetRequest` values have been deinitialized.
    pub fn deinit(self: *AssetService) void {
        var owner_groups = self.owner_task_groups.valueIterator();
        while (owner_groups.next()) |registration| {
            _ = registration.pool.cancelAndWaitGroup(registration.group);
        }
        self.event_queue.deinit();
        self.collectGarbage();
        self.retired_allocs.deinit(self.allocator);
        self.retired_typed.deinit(self.allocator);
        for (self.assets.items) |slot| {
            if (slot.uri.len > 0) self.allocator.free(slot.uri);
            if (slot.alive) {
                if (slot.typed_value) |value| slot.typed_destroy.?(self.allocator, value);
                self.allocator.free(slot.kind);
                self.allocator.free(slot.bytes);
            }
            for (slot.diagnostics.items) |d| self.allocator.free(d.message);
        }
        for (self.assets.items) |*slot| {
            slot.dependencies.deinit(self.allocator);
            slot.sub_assets.deinit(self.allocator);
            slot.diagnostics.deinit(self.allocator);
        }
        self.assets.deinit(self.allocator);
        self.free_indices.deinit(self.allocator);
        for (self.importers.items) |imp| {
            self.allocator.free(imp.id);
            self.allocator.free(imp.extension);
        }
        self.importers.deinit(self.allocator);
        self.source_registry.deinit();
        self.loader_registry.deinit();
        self.processor_registry.deinit();
        self.uri_to_index.deinit(self.allocator);
        var pending = self.pending_imports.keyIterator();
        while (pending.next()) |uri| self.allocator.free(uri.*);
        self.pending_imports.deinit(self.allocator);
        self.owner_task_groups.deinit(self.allocator);
    }

    // -------------------------------------------------------------------------
    // Registries: Sources, Loaders, Importers, Processors
    // -------------------------------------------------------------------------

    /// Registers an asset source for a URI scheme (e.g. `"project"`, `"memory"`).
    pub fn registerSource(self: *AssetService, desc: AssetSourceDescriptor) !void {
        try self.source_registry.registerSource(desc);
    }

    /// Unregisters all sources owned by `owner_id`.
    pub fn unregisterSourcesByOwner(self: *AssetService, owner_id: u64) usize {
        return self.source_registry.unregisterSourcesByOwner(owner_id);
    }

    /// Resolves the highest-priority source for `scheme`.
    pub fn resolveSource(self: *const AssetService, scheme: []const u8) ?AssetSourceDescriptor {
        return self.source_registry.resolveSource(scheme);
    }

    /// Registers an extension-matched `AssetLoaderDescriptor`.
    pub fn registerLoader(self: *AssetService, desc: AssetLoaderDescriptor) !void {
        try self.loader_registry.registerLoader(desc);
    }

    /// Unregisters all loaders owned by `owner_id` and cancels any owned async tasks.
    pub fn unregisterLoadersByOwner(self: *AssetService, owner_id: u64) usize {
        const removed = self.loader_registry.unregisterLoadersByOwner(owner_id);
        if (self.owner_task_groups.fetchRemove(owner_id)) |entry| {
            _ = entry.value.pool.cancelAndWaitGroup(entry.value.group);
        }
        return removed;
    }

    /// Resolves the highest-priority loader matching `uri`'s extension.
    pub fn resolveLoader(self: *const AssetService, uri: []const u8) ?AssetLoaderDescriptor {
        return self.loader_registry.resolveLoader(uri);
    }

    /// Registers an asset processor for `target_kind`.
    pub fn registerProcessor(self: *AssetService, desc: AssetProcessorDescriptor) !void {
        try self.processor_registry.registerProcessor(desc);
    }

    /// Unregisters all processors owned by `owner_id`.
    pub fn unregisterProcessorsByOwner(self: *AssetService, owner_id: u64) usize {
        return self.processor_registry.unregisterProcessorsByOwner(owner_id);
    }

    /// Resolves the highest-priority processor for `kind`.
    pub fn resolveProcessor(self: *const AssetService, kind: []const u8) ?AssetProcessorDescriptor {
        return self.processor_registry.resolveProcessor(kind);
    }

    /// Registers an importer for a file extension (e.g., `.png`, `.novaui`, `.json`).
    pub fn registerImporter(self: *AssetService, desc: ImporterDescriptor) !void {
        const id_copy = try self.allocator.dupe(u8, desc.id);
        errdefer self.allocator.free(id_copy);
        const ext_copy = try self.allocator.dupe(u8, desc.extension);
        errdefer self.allocator.free(ext_copy);

        try self.importers.append(self.allocator, .{
            .id = id_copy,
            .extension = ext_copy,
            .priority = desc.priority,
            .owner_id = desc.owner_id,
            .import_fn = desc.import_fn,
        });
    }

    /// Unregisters all importers owned by `owner_id` (safe module/plugin unload).
    /// Keep this service and each request's task pool alive until its `AssetRequest` is deinitialized.
    pub fn unregisterImportersByOwner(self: *AssetService, owner_id: u64) usize {
        var removed: usize = 0;
        var i: usize = 0;
        while (i < self.importers.items.len) {
            if (self.importers.items[i].owner_id == owner_id) {
                const imp = self.importers.orderedRemove(i);
                self.allocator.free(imp.id);
                self.allocator.free(imp.extension);
                removed += 1;
            } else {
                i += 1;
            }
        }
        if (self.owner_task_groups.fetchRemove(owner_id)) |entry| {
            _ = entry.value.pool.cancelAndWaitGroup(entry.value.group);
        }
        return removed;
    }

    /// Selects the highest-priority importer matching the URI's extension (case-insensitive).
    pub fn resolveImporter(self: *const AssetService, uri: []const u8) ?ImporterDescriptor {
        const base = if (std.mem.indexOfScalar(u8, uri, '#')) |idx| uri[0..idx] else uri;
        var best: ?ImporterDescriptor = null;
        for (self.importers.items) |imp| {
            if (base.len >= imp.extension.len and
                std.ascii.eqlIgnoreCase(base[base.len - imp.extension.len ..], imp.extension))
            {
                if (best == null or imp.priority > best.?.priority) {
                    best = imp;
                }
            }
        }
        return best;
    }

    // -------------------------------------------------------------------------
    // Loading (Bytes, URIs, Typed, Settings, Async)
    // -------------------------------------------------------------------------

    /// Imports `raw_source` for `uri` or returns the cached `AssetHandle` if already loaded.
    pub fn loadFromBytes(self: *AssetService, uri: []const u8, raw_source: []const u8) !AssetHandle {
        if (self.uri_to_index.get(uri)) |idx| {
            const slot = &self.assets.items[idx];
            if (slot.alive) {
                return .{ .index = idx, .generation = slot.generation };
            }
        }

        const importer = self.resolveImporter(uri) orelse return error.ImporterNotFound;
        const artifact = try importer.import_fn(self.allocator, uri, raw_source);
        return self.commitImportedArtifact(uri, artifact, std.hash.Wyhash.hash(0, raw_source));
    }

    /// Loads an asset by URI using a registered `AssetSource` and `AssetLoader` or `Importer`.
    /// Supports `#label` fragments to resolve sub-assets produced by the parent asset's loader.
    pub fn loadUri(self: *AssetService, uri: []const u8) !AssetHandle {
        return self.loadUriInternal(uri, null, 0, null);
    }

    /// Loads an asset by URI and returns a strongly typed handle `TypedAssetHandle(T)`.
    pub fn load(self: *AssetService, comptime T: type, uri: []const u8) !TypedAssetHandle(T) {
        const handle = try self.loadUriInternal(uri, null, 0, null);
        const type_id = std.hash.Wyhash.hash(0, @typeName(T));
        if (!self.hasTyped(handle, type_id, @typeName(T))) return error.AssetTypeMismatch;
        return .{ .raw = handle };
    }

    /// Loads an asset by URI with typed import `settings` exposed via `AssetLoadContext.getImportSettings`.
    pub fn loadWithSettings(self: *AssetService, comptime T: type, uri: []const u8, settings: anytype) !TypedAssetHandle(T) {
        const SettingsType = @TypeOf(settings);
        const info = @typeInfo(SettingsType);
        const ptr: *const anyopaque = if (info == .pointer) @ptrCast(settings) else @ptrCast(&settings);
        const RawSettings = if (info == .pointer) info.pointer.child else SettingsType;
        const settings_type_id = std.hash.Wyhash.hash(0, @typeName(RawSettings));
        const handle = try self.loadUriInternal(uri, ptr, settings_type_id, @typeName(RawSettings));
        const type_id = std.hash.Wyhash.hash(0, @typeName(T));
        if (!self.hasTyped(handle, type_id, @typeName(T))) return error.AssetTypeMismatch;
        return .{ .raw = handle };
    }

    fn loadUriInternal(
        self: *AssetService,
        uri: []const u8,
        settings_ptr: ?*const anyopaque,
        settings_type_id: u64,
        settings_type_name: ?[]const u8,
    ) !AssetHandle {
        const parsed = try AssetUri.parse(uri);

        // Fast path: exact URI already cached
        if (self.uri_to_index.get(uri)) |idx| {
            const slot = &self.assets.items[idx];
            if (slot.alive) return .{ .index = idx, .generation = slot.generation };
        }

        const base_uri = try parsed.formatBase(self.allocator);
        defer self.allocator.free(base_uri);

        if (parsed.label == null) {
            if (self.uri_to_index.get(base_uri)) |idx| {
                const slot = &self.assets.items[idx];
                if (slot.alive) return .{ .index = idx, .generation = slot.generation };
            }
        }

        // Ensure base asset is loaded
        const base_already_loaded = if (self.uri_to_index.get(base_uri)) |idx| self.assets.items[idx].alive else false;
        if (!base_already_loaded) {
            const source = self.resolveSource(parsed.scheme) orelse {
                self.event_queue.emit(self.event_bus, .failed, .{ .index = 0, .generation = 0 }, base_uri, 0, "AssetSourceNotFound");
                return error.AssetSourceNotFound;
            };
            const raw_bytes = source.vtable.read(source.context, self.allocator, parsed.path) catch |err| {
                self.event_queue.emit(self.event_bus, .failed, .{ .index = 0, .generation = 0 }, base_uri, 0, @errorName(err));
                return err;
            };
            defer self.allocator.free(raw_bytes);

            const mtime = if (source.vtable.last_modified) |lm| lm(source.context, parsed.path) else null;

            if (self.resolveLoader(base_uri) != null) {
                _ = try self.loadWithLoaderFromBytes(base_uri, raw_bytes, mtime, settings_ptr, settings_type_id, settings_type_name);
            } else if (self.resolveImporter(base_uri)) |importer| {
                const artifact = importer.import_fn(self.allocator, base_uri, raw_bytes) catch |err| {
                    self.event_queue.emit(self.event_bus, .failed, .{ .index = 0, .generation = 0 }, base_uri, 0, @errorName(err));
                    return err;
                };
                const h = try self.commitImportedArtifact(base_uri, artifact, std.hash.Wyhash.hash(0, raw_bytes));
                if (self.getSlotMut(h)) |slot| {
                    slot.source_last_modified = mtime;
                }
                if (self.isLoadedWithDependencies(h)) {
                    self.event_queue.emit(self.event_bus, .loaded_with_dependencies, h, base_uri, self.getVersion(h) orelse 1, null);
                }
            } else {
                self.event_queue.emit(self.event_bus, .failed, .{ .index = 0, .generation = 0 }, base_uri, 0, "ImporterNotFound");
                return error.ImporterNotFound;
            }
        }

        if (parsed.label) |label| {
            const base_idx = self.uri_to_index.get(base_uri) orelse return error.SubAssetNotFound;
            const base_slot = &self.assets.items[base_idx];
            if (!base_slot.alive) return error.SubAssetNotFound;
            const parent_handle: AssetHandle = .{ .index = base_idx, .generation = base_slot.generation };
            return self.getSubAsset(parent_handle, label) orelse error.SubAssetNotFound;
        }

        const idx = self.uri_to_index.get(base_uri) orelse return error.AssetNotFound;
        const slot = &self.assets.items[idx];
        return .{ .index = idx, .generation = slot.generation };
    }

    fn loadWithLoaderFromBytes(
        self: *AssetService,
        base_uri: []const u8,
        raw_bytes: []const u8,
        source_mtime: ?i128,
        settings_ptr: ?*const anyopaque,
        settings_type_id: u64,
        settings_type_name: ?[]const u8,
    ) !AssetHandle {
        const ldr = self.resolveLoader(base_uri) orelse return error.LoaderNotFound;
        const parsed = try AssetUri.parse(base_uri);

        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();

        var ctx = AssetLoadContext{
            .uri = base_uri,
            .scheme = parsed.scheme,
            .path = parsed.path,
            .allocator = self.allocator,
            .temp_allocator = arena.allocator(),
            .loader_context = ldr.context,
            .settings_ptr = settings_ptr,
            .settings_type_id = settings_type_id,
            .settings_type_name = settings_type_name,
            .host_ptr = @ptrCast(self),
            .host_vtable = &host_vtable,
        };

        ldr.vtable.load(&ctx, raw_bytes) catch |err| {
            ctx.rollback();
            self.event_queue.emit(self.event_bus, .failed, .{ .index = 0, .generation = 0 }, base_uri, 0, @errorName(err));
            return err;
        };

        return self.commitLoaderContext(&ctx, std.hash.Wyhash.hash(0, raw_bytes), source_mtime) catch |err| {
            ctx.rollback();
            self.event_queue.emit(self.event_bus, .failed, .{ .index = 0, .generation = 0 }, base_uri, 0, @errorName(err));
            return err;
        };
    }

    fn commitLoaderContext(
        self: *AssetService,
        ctx: *AssetLoadContext,
        source_hash: u64,
        source_mtime: ?i128,
    ) !AssetHandle {
        const kind_owned = ctx.primary_kind orelse try self.allocator.dupe(u8, "asset/loaded");
        ctx.primary_kind = null;
        errdefer self.allocator.free(kind_owned);

        const bytes_owned = ctx.primary_bytes orelse try self.allocator.dupe(u8, &.{});
        ctx.primary_bytes = null;
        errdefer self.allocator.free(bytes_owned);

        const uri_copy = try self.allocator.dupe(u8, ctx.uri);
        errdefer self.allocator.free(uri_copy);

        try self.uri_to_index.ensureUnusedCapacity(self.allocator, 1);
        if (self.free_indices.items.len == 0) try self.assets.ensureUnusedCapacity(self.allocator, 1);

        const handle: AssetHandle = blk: {
            if (self.free_indices.pop()) |reused_idx| {
                const slot = &self.assets.items[reused_idx];
                const gen = if (slot.generation == 0) @as(u32, 1) else slot.generation;
                self.uri_to_index.putAssumeCapacity(uri_copy, reused_idx);
                slot.* = .{
                    .uri = uri_copy,
                    .kind = kind_owned,
                    .bytes = bytes_owned,
                    .content_hash = source_hash,
                    .version = 1,
                    .generation = gen,
                    .alive = true,
                    .load_state = .ready,
                    .gpu_state = .cpu_only,
                    .ref_count = 0,
                    .source_last_modified = source_mtime,
                    .dependencies = slot.dependencies,
                    .sub_assets = slot.sub_assets,
                    .diagnostics = slot.diagnostics,
                    .typed_value = ctx.primary_typed_value,
                    .typed_type_id = ctx.primary_typed_type_id,
                    .typed_name = ctx.primary_typed_name,
                    .typed_decode = ctx.primary_typed_decode,
                    .typed_destroy = ctx.primary_typed_destroy,
                };
                break :blk .{ .index = reused_idx, .generation = gen };
            }
            const idx: u32 = @intCast(self.assets.items.len);
            self.assets.appendAssumeCapacity(.{
                .uri = uri_copy,
                .kind = kind_owned,
                .bytes = bytes_owned,
                .content_hash = source_hash,
                .version = 1,
                .generation = 1,
                .alive = true,
                .load_state = .ready,
                .gpu_state = .cpu_only,
                .ref_count = 0,
                .source_last_modified = source_mtime,
                .typed_value = ctx.primary_typed_value,
                .typed_type_id = ctx.primary_typed_type_id,
                .typed_name = ctx.primary_typed_name,
                .typed_decode = ctx.primary_typed_decode,
                .typed_destroy = ctx.primary_typed_destroy,
            });
            self.uri_to_index.putAssumeCapacity(uri_copy, idx);
            break :blk .{ .index = idx, .generation = 1 };
        };

        // Transfer ownership of typed primary, dependencies, sub-assets, and diagnostics
        ctx.primary_typed_value = null;
        ctx.primary_typed_destroy = null;

        const slot = self.getSlotMut(handle).?;
        for (ctx.staged_dependencies.items) |dep| {
            self.addDependency(handle, dep) catch {};
        }
        try slot.sub_assets.appendSlice(self.allocator, ctx.staged_sub_assets.items);
        try slot.diagnostics.appendSlice(self.allocator, ctx.diagnostics.items);
        ctx.diagnostics.clearRetainingCapacity();

        // Emit added events for staged sub-assets, then primary asset
        for (slot.sub_assets.items) |sub_h| {
            if (self.getSlotMut(sub_h)) |sub_slot| {
                self.event_queue.emit(self.event_bus, .added, sub_h, sub_slot.uri, sub_slot.version, null);
            }
        }
        self.event_queue.emit(self.event_bus, .added, handle, ctx.uri, 1, null);
        if (self.isLoadedWithDependencies(handle)) {
            self.event_queue.emit(self.event_bus, .loaded_with_dependencies, handle, ctx.uri, 1, null);
        }

        ctx.finishCommit();
        return handle;
    }

    const host_vtable = AssetLoadContext.HostVTable{
        .load_uri = hostLoadUri,
        .has_typed = hostHasTyped,
        .stage_sub_asset_bytes = hostStageSubAssetBytes,
        .stage_sub_asset_typed = hostStageSubAssetTyped,
        .rollback_sub_asset = hostRollbackSubAsset,
        .get_bytes = hostGetBytes,
    };

    fn hostLoadUri(host: *anyopaque, uri: []const u8) anyerror!AssetHandle {
        const self: *AssetService = @ptrCast(@alignCast(host));
        return self.loadUri(uri);
    }

    fn hostHasTyped(host: *anyopaque, handle: AssetHandle, type_id: u64, type_name: []const u8) bool {
        const self: *AssetService = @ptrCast(@alignCast(host));
        return self.hasTyped(handle, type_id, type_name);
    }

    fn hostStageSubAssetBytes(host: *anyopaque, sub_uri: []const u8, kind: []const u8, bytes: []const u8) anyerror!AssetHandle {
        const self: *AssetService = @ptrCast(@alignCast(host));
        const kind_copy = try self.allocator.dupe(u8, kind);
        errdefer self.allocator.free(kind_copy);
        const bytes_copy = try self.allocator.dupe(u8, bytes);
        errdefer self.allocator.free(bytes_copy);

        return self.insertSubAssetSlot(sub_uri, kind_copy, bytes_copy, null, 0, null, null, null);
    }

    fn hostStageSubAssetTyped(
        host: *anyopaque,
        sub_uri: []const u8,
        kind: []const u8,
        value: *anyopaque,
        type_id: u64,
        type_name: []const u8,
        decode_fn: ?*const fn (std.mem.Allocator, []const u8) anyerror!*anyopaque,
        destroy_fn: *const fn (std.mem.Allocator, *anyopaque) void,
    ) anyerror!AssetHandle {
        const self: *AssetService = @ptrCast(@alignCast(host));
        const kind_copy = try self.allocator.dupe(u8, kind);
        errdefer self.allocator.free(kind_copy);
        const empty_bytes = try self.allocator.dupe(u8, &.{});
        errdefer self.allocator.free(empty_bytes);

        return self.insertSubAssetSlot(sub_uri, kind_copy, empty_bytes, value, type_id, type_name, decode_fn, destroy_fn);
    }

    fn insertSubAssetSlot(
        self: *AssetService,
        sub_uri: []const u8,
        kind_owned: []u8,
        bytes_owned: []u8,
        typed_value: ?*anyopaque,
        typed_type_id: u64,
        typed_name: ?[]const u8,
        typed_decode: ?*const fn (std.mem.Allocator, []const u8) anyerror!*anyopaque,
        typed_destroy: ?*const fn (std.mem.Allocator, *anyopaque) void,
    ) !AssetHandle {
        if (self.uri_to_index.get(sub_uri)) |idx| {
            if (self.assets.items[idx].alive) return error.DuplicateSubAsset;
        }
        const uri_copy = try self.allocator.dupe(u8, sub_uri);
        errdefer self.allocator.free(uri_copy);
        try self.uri_to_index.ensureUnusedCapacity(self.allocator, 1);
        if (self.free_indices.items.len == 0) try self.assets.ensureUnusedCapacity(self.allocator, 1);

        const hash = std.hash.Wyhash.hash(0, bytes_owned);
        if (self.free_indices.pop()) |reused_idx| {
            const slot = &self.assets.items[reused_idx];
            const gen = if (slot.generation == 0) @as(u32, 1) else slot.generation;
            self.uri_to_index.putAssumeCapacity(uri_copy, reused_idx);
            slot.* = .{
                .uri = uri_copy,
                .kind = kind_owned,
                .bytes = bytes_owned,
                .content_hash = hash,
                .version = 1,
                .generation = gen,
                .alive = true,
                .load_state = .ready,
                .gpu_state = .cpu_only,
                .ref_count = 0,
                .dependencies = slot.dependencies,
                .sub_assets = slot.sub_assets,
                .diagnostics = slot.diagnostics,
                .typed_value = typed_value,
                .typed_type_id = typed_type_id,
                .typed_name = typed_name,
                .typed_decode = typed_decode,
                .typed_destroy = typed_destroy,
            };
            return .{ .index = reused_idx, .generation = gen };
        }

        const idx: u32 = @intCast(self.assets.items.len);
        self.assets.appendAssumeCapacity(.{
            .uri = uri_copy,
            .kind = kind_owned,
            .bytes = bytes_owned,
            .content_hash = hash,
            .version = 1,
            .generation = 1,
            .alive = true,
            .load_state = .ready,
            .gpu_state = .cpu_only,
            .ref_count = 0,
            .typed_value = typed_value,
            .typed_type_id = typed_type_id,
            .typed_name = typed_name,
            .typed_decode = typed_decode,
            .typed_destroy = typed_destroy,
        });
        self.uri_to_index.putAssumeCapacity(uri_copy, idx);
        return .{ .index = idx, .generation = 1 };
    }

    fn hostRollbackSubAsset(host: *anyopaque, handle: AssetHandle) void {
        const self: *AssetService = @ptrCast(@alignCast(host));
        _ = self.unloadInternal(handle, false);
    }

    fn hostGetBytes(host: *anyopaque, handle: AssetHandle) ?[]const u8 {
        const self: *AssetService = @ptrCast(@alignCast(host));
        return self.getBytes(handle);
    }

    /// Schedules import work on a shared task pool. The request owns copies of source bytes and
    /// URI, and `complete` publishes the result into this service on the calling thread.
    pub fn requestImport(self: *AssetService, pool: *engine.TaskPool, uri: []const u8, raw_source: []const u8) !AssetRequest {
        if (self.uri_to_index.get(uri)) |idx| {
            if (self.assets.items[idx].alive) return error.AssetAlreadyLoaded;
        }
        if (self.pending_imports.contains(uri)) return error.AssetImportAlreadyPending;
        const importer = self.resolveImporter(uri) orelse return error.ImporterNotFound;
        const owner_id = importer.owner_id;
        const owner_identity = if (owner_id == 0) null else try self.taskGroupForOwner(pool, owner_id);
        const group = if (owner_identity) |identity| identity.group else engine.TaskGroup.none;
        errdefer if (owner_identity) |identity| self.removeIdleOwnerTaskGroup(identity);
        const request_uri = try self.allocator.dupe(u8, uri);
        errdefer self.allocator.free(request_uri);
        const context_uri = try self.allocator.dupe(u8, uri);
        errdefer self.allocator.free(context_uri);
        const context_source = try self.allocator.dupe(u8, raw_source);
        errdefer self.allocator.free(context_source);
        const pending_uri = try self.allocator.dupe(u8, uri);
        var pending_inserted = false;
        errdefer if (!pending_inserted) self.allocator.free(pending_uri);
        const token = self.next_request_token;
        self.next_request_token = std.math.add(u64, token, 1) catch return error.RequestTokenExhausted;
        try self.pending_imports.put(self.allocator, pending_uri, token);
        pending_inserted = true;
        errdefer self.finishImport(uri, token);
        const context = AsyncImportContext{
            .allocator = self.allocator,
            .uri = context_uri,
            .source = context_source,
            .import_fn = importer.import_fn,
        };
        const task = try pool.submitOwned(AssetArtifact, context, runAsyncImport, .{ .class = .io, .group = group }, AsyncImportContext.deinit, destroyAsyncArtifact);
        if (owner_identity) |identity| self.owner_task_groups.getPtr(identity.owner_id).?.active_requests += 1;
        return .{
            .allocator = self.allocator,
            .service = self,
            .uri = request_uri,
            .source_hash = std.hash.Wyhash.hash(0, raw_source),
            .task = task,
            .pending_token = token,
            .owner_identity = owner_identity,
            .mode = .importer_artifact,
        };
    }

    /// Schedules an asynchronous URI load on `pool`. Source I/O runs on the worker thread;
    /// `AssetRequest.complete()` publishes the asset on the caller thread.
    pub fn requestLoad(self: *AssetService, pool: *engine.TaskPool, uri: []const u8) !AssetRequest {
        const parsed = try AssetUri.parse(uri);
        const base_uri = try parsed.formatBase(self.allocator);
        defer self.allocator.free(base_uri);

        if (self.uri_to_index.get(base_uri)) |idx| {
            if (self.assets.items[idx].alive) return error.AssetAlreadyLoaded;
        }
        if (self.pending_imports.contains(base_uri)) return error.AssetImportAlreadyPending;

        const source = self.resolveSource(parsed.scheme) orelse return error.AssetSourceNotFound;

        if (self.resolveLoader(base_uri)) |ldr| {
            const owner_id = ldr.owner_id;
            const owner_identity = if (owner_id == 0) null else try self.taskGroupForOwner(pool, owner_id);
            const group = if (owner_identity) |identity| identity.group else engine.TaskGroup.none;
            errdefer if (owner_identity) |identity| self.removeIdleOwnerTaskGroup(identity);

            const request_uri = try self.allocator.dupe(u8, base_uri);
            errdefer self.allocator.free(request_uri);
            const path_copy = try self.allocator.dupe(u8, parsed.path);
            errdefer self.allocator.free(path_copy);
            const pending_uri = try self.allocator.dupe(u8, base_uri);
            var pending_inserted = false;
            errdefer if (!pending_inserted) self.allocator.free(pending_uri);
            const token = self.next_request_token;
            self.next_request_token = std.math.add(u64, token, 1) catch return error.RequestTokenExhausted;
            try self.pending_imports.put(self.allocator, pending_uri, token);
            pending_inserted = true;
            errdefer self.finishImport(base_uri, token);

            const context = AsyncSourceReadContext{
                .allocator = self.allocator,
                .path = path_copy,
                .read_fn = source.vtable.read,
                .source_ctx = source.context,
            };
            const task = try pool.submitOwned(AssetArtifact, context, runAsyncSourceRead, .{ .class = .io, .group = group }, AsyncSourceReadContext.deinit, destroyAsyncArtifact);
            if (owner_identity) |identity| self.owner_task_groups.getPtr(identity.owner_id).?.active_requests += 1;
            return .{
                .allocator = self.allocator,
                .service = self,
                .uri = request_uri,
                .source_hash = 0,
                .task = task,
                .pending_token = token,
                .owner_identity = owner_identity,
                .mode = .loader_raw_source,
            };
        }

        const raw_bytes = try source.vtable.read(source.context, self.allocator, parsed.path);
        defer self.allocator.free(raw_bytes);
        return self.requestImport(pool, base_uri, raw_bytes);
    }

    fn taskGroupForOwner(self: *AssetService, pool: *engine.TaskPool, owner_id: u64) !OwnerTaskIdentity {
        if (self.owner_task_groups.get(owner_id)) |registration| {
            if (registration.pool != pool) return error.OwnerUsesDifferentTaskPool;
            return .{ .owner_id = owner_id, .group = registration.group, .generation = registration.generation };
        }
        const group = try pool.createGroup();
        errdefer _ = pool.cancelAndWaitGroup(group);
        const generation = self.next_owner_generation;
        self.next_owner_generation = std.math.add(u64, generation, 1) catch return error.OwnerGenerationExhausted;
        try self.owner_task_groups.put(self.allocator, owner_id, .{ .pool = pool, .group = group, .generation = generation });
        return .{ .owner_id = owner_id, .group = group, .generation = generation };
    }

    fn removeIdleOwnerTaskGroup(self: *AssetService, identity: OwnerTaskIdentity) void {
        const registration = self.owner_task_groups.get(identity.owner_id) orelse return;
        if (!sameOwnerTaskIdentity(registration, identity) or registration.active_requests != 0) return;
        if (self.owner_task_groups.fetchRemove(identity.owner_id)) |entry| {
            _ = entry.value.pool.cancelAndWaitGroup(entry.value.group);
        }
    }

    fn releaseOwnerTask(self: *AssetService, identity: OwnerTaskIdentity) void {
        const registration = self.owner_task_groups.getPtr(identity.owner_id) orelse return;
        if (!sameOwnerTaskIdentity(registration.*, identity)) return;
        std.debug.assert(registration.active_requests > 0);
        registration.active_requests -= 1;
        if (registration.active_requests == 0) {
            if (self.owner_task_groups.fetchRemove(identity.owner_id)) |entry| {
                _ = entry.value.pool.cancelAndWaitGroup(entry.value.group);
            }
        }
    }

    fn sameOwnerTaskIdentity(registration: OwnerTaskGroup, identity: OwnerTaskIdentity) bool {
        return registration.group.id == identity.group.id and
            registration.group.pool_id == identity.group.pool_id and registration.generation == identity.generation;
    }

    fn finishImport(self: *AssetService, uri: []const u8, token: u64) void {
        if (self.pending_imports.get(uri) != token) return;
        if (self.pending_imports.fetchRemove(uri)) |entry| self.allocator.free(entry.key);
    }

    /// Takes ownership of an imported artifact on both success and failure.
    pub fn commitImportedArtifact(self: *AssetService, uri: []const u8, artifact: AssetArtifact, source_hash: u64) !AssetHandle {
        var pending = artifact;
        errdefer freeArtifact(self.allocator, &pending);
        if (self.uri_to_index.get(uri)) |idx| {
            const slot = &self.assets.items[idx];
            if (slot.alive) {
                freeArtifact(self.allocator, &pending);
                return .{ .index = idx, .generation = slot.generation };
            }
        }
        const uri_copy = try self.allocator.dupe(u8, uri);
        errdefer self.allocator.free(uri_copy);
        try self.uri_to_index.ensureUnusedCapacity(self.allocator, 1);
        if (self.free_indices.items.len == 0) try self.assets.ensureUnusedCapacity(self.allocator, 1);
        if (self.free_indices.pop()) |reused_idx| {
            const slot = &self.assets.items[reused_idx];
            const gen = if (slot.generation == 0) @as(u32, 1) else slot.generation;
            self.uri_to_index.putAssumeCapacity(uri_copy, reused_idx);
            slot.* = .{
                .uri = uri_copy,
                .kind = pending.kind,
                .bytes = pending.bytes,
                .content_hash = source_hash,
                .version = 1,
                .generation = gen,
                .alive = true,
                .load_state = .ready,
                .gpu_state = .cpu_only,
                .ref_count = 0,
                .dependencies = slot.dependencies,
                .sub_assets = slot.sub_assets,
                .diagnostics = slot.diagnostics,
            };
            pending = undefined;
            const h: AssetHandle = .{ .index = reused_idx, .generation = gen };
            self.event_queue.emit(self.event_bus, .added, h, uri_copy, 1, null);
            return h;
        }
        const idx: u32 = @intCast(self.assets.items.len);
        self.assets.appendAssumeCapacity(.{
            .uri = uri_copy,
            .kind = pending.kind,
            .bytes = pending.bytes,
            .content_hash = source_hash,
            .version = 1,
            .generation = 1,
            .alive = true,
            .load_state = .ready,
            .gpu_state = .cpu_only,
            .ref_count = 0,
        });
        self.uri_to_index.putAssumeCapacity(uri_copy, idx);
        pending = undefined;
        const h: AssetHandle = .{ .index = idx, .generation = 1 };
        self.event_queue.emit(self.event_bus, .added, h, uri_copy, 1, null);
        return h;
    }

    /// Loads and decodes an asset into a cached, strongly typed payload. Decoders should return
    /// values owned by `allocator`; `destroy` releases any nested allocations before storage frees
    /// the value itself. Reload re-decodes before swapping, so decoder failure leaves the old value.
    pub fn loadTypedFromBytes(
        self: *AssetService,
        comptime T: type,
        uri: []const u8,
        raw_source: []const u8,
        comptime decode: fn (std.mem.Allocator, []const u8) anyerror!T,
        comptime destroy: fn (std.mem.Allocator, *T) void,
    ) !TypedAssetHandle(T) {
        const raw = try self.loadFromBytes(uri, raw_source);
        const slot = self.getSlotMut(raw).?;
        const type_id = std.hash.Wyhash.hash(0, @typeName(T));
        if (slot.typed_value) |existing| {
            if (slot.typed_type_id != type_id or !std.mem.eql(u8, slot.typed_name.?, @typeName(T))) return error.AssetTypeMismatch;
            _ = existing;
            return .{ .raw = raw };
        }
        const Adapter = struct {
            fn decodeErased(allocator: std.mem.Allocator, bytes: []const u8) anyerror!*anyopaque {
                const value = try allocator.create(T);
                errdefer allocator.destroy(value);
                value.* = try decode(allocator, bytes);
                return value;
            }
            fn destroyErased(allocator: std.mem.Allocator, erased_ptr: *anyopaque) void {
                const value: *T = @ptrCast(@alignCast(erased_ptr));
                destroy(allocator, value);
                allocator.destroy(value);
            }
        };
        const value = try Adapter.decodeErased(self.allocator, slot.bytes);
        slot.typed_value = value;
        slot.typed_type_id = type_id;
        slot.typed_name = @typeName(T);
        slot.typed_decode = Adapter.decodeErased;
        slot.typed_destroy = Adapter.destroyErased;
        return .{ .raw = raw };
    }

    pub fn getTyped(self: *const AssetService, comptime T: type, handle: AssetHandle) ?*const T {
        if (handle.index >= self.assets.items.len) return null;
        const slot = &self.assets.items[handle.index];
        if (!slot.alive or slot.generation != handle.generation or slot.typed_type_id != std.hash.Wyhash.hash(0, @typeName(T)) or
            slot.typed_name == null or !std.mem.eql(u8, slot.typed_name.?, @typeName(T))) return null;
        const value = slot.typed_value orelse return null;
        return @ptrCast(@alignCast(value));
    }

    fn hasTyped(self: *const AssetService, handle: AssetHandle, type_id: u64, type_name: []const u8) bool {
        if (handle.index >= self.assets.items.len) return false;
        const slot = &self.assets.items[handle.index];
        if (!slot.alive or slot.generation != handle.generation) return false;
        return slot.typed_value != null and
            slot.typed_type_id == type_id and
            slot.typed_name != null and
            std.mem.eql(u8, slot.typed_name.?, type_name);
    }

    /// Looks up a sub-asset produced by `parent` under `#label`.
    pub fn getSubAsset(self: *const AssetService, parent: AssetHandle, label: []const u8) ?AssetHandle {
        if (parent.index >= self.assets.items.len) return null;
        const slot = &self.assets.items[parent.index];
        if (!slot.alive or slot.generation != parent.generation) return null;

        var buf: [1024]u8 = undefined;
        const sub_uri = std.fmt.bufPrint(&buf, "{s}#{s}", .{ slot.uri, label }) catch return null;
        const idx = self.uri_to_index.get(sub_uri) orelse return null;
        const sub_slot = &self.assets.items[idx];
        if (!sub_slot.alive) return null;
        return .{ .index = idx, .generation = sub_slot.generation };
    }

    /// Looks up a typed sub-asset produced by `parent` under `#label`.
    pub fn getSubAssetTyped(self: *const AssetService, comptime T: type, parent: AssetHandle, label: []const u8) ?TypedAssetHandle(T) {
        const sub = self.getSubAsset(parent, label) orelse return null;
        const type_id = std.hash.Wyhash.hash(0, @typeName(T));
        if (!self.hasTyped(sub, type_id, @typeName(T))) return null;
        return .{ .raw = sub };
    }

    // -------------------------------------------------------------------------
    // Lifecycle, Ownership, Diagnostics & GPU Residency
    // -------------------------------------------------------------------------

    /// Returns the load lifecycle state of `handle`, or `null` if stale.
    pub fn getLoadState(self: *const AssetService, handle: AssetHandle) ?AssetLoadState {
        if (handle.index >= self.assets.items.len) return null;
        const slot = &self.assets.items[handle.index];
        if (!slot.alive or slot.generation != handle.generation) return null;
        return slot.load_state;
    }

    /// Returns `true` when `handle` is live, `.ready`, and all transitive dependencies are live and `.ready`.
    pub fn isLoadedWithDependencies(self: *const AssetService, handle: AssetHandle) bool {
        return self.isLoadedWithDependenciesDepth(handle, self.assets.items.len);
    }

    fn isLoadedWithDependenciesDepth(self: *const AssetService, handle: AssetHandle, budget: usize) bool {
        if (handle.index >= self.assets.items.len) return false;
        const slot = &self.assets.items[handle.index];
        if (!slot.alive or slot.generation != handle.generation or slot.load_state != .ready) return false;
        if (budget == 0) return false;
        for (slot.dependencies.items) |dep| {
            if (!self.isLoadedWithDependenciesDepth(dep, budget - 1)) return false;
        }
        return true;
    }

    /// Returns loader diagnostics recorded for `handle` (empty for stale handles).
    pub fn getDiagnostics(self: *const AssetService, handle: AssetHandle) []const AssetDiagnostic {
        if (handle.index >= self.assets.items.len) return &.{};
        const slot = &self.assets.items[handle.index];
        if (!slot.alive or slot.generation != handle.generation) return &.{};
        return slot.diagnostics.items;
    }

    /// Returns the GPU residency state of `handle`, or `null` if stale.
    pub fn getGpuState(self: *const AssetService, handle: AssetHandle) ?GpuResidencyState {
        if (handle.index >= self.assets.items.len) return null;
        const slot = &self.assets.items[handle.index];
        if (!slot.alive or slot.generation != handle.generation) return null;
        return slot.gpu_state;
    }

    /// Updates the GPU residency state of `handle`. Returns `false` if stale.
    pub fn setGpuState(self: *AssetService, handle: AssetHandle, state: GpuResidencyState) bool {
        const slot = self.getSlotMut(handle) orelse return false;
        slot.gpu_state = state;
        return true;
    }

    /// Increments the explicit reference count of `handle`.
    pub fn retain(self: *AssetService, handle: AssetHandle) !void {
        const slot = self.getSlotMut(handle) orelse return error.InvalidAssetHandle;
        slot.ref_count = std.math.add(u32, slot.ref_count, 1) catch return error.RefCountOverflow;
    }

    /// Decrements the explicit reference count of `handle` (no-op if stale or already zero).
    pub fn release(self: *AssetService, handle: AssetHandle) void {
        const slot = self.getSlotMut(handle) orelse return;
        if (slot.ref_count > 0) slot.ref_count -= 1;
    }

    /// Returns the current explicit reference count of `handle` (0 if stale).
    pub fn refCount(self: *const AssetService, handle: AssetHandle) u32 {
        if (handle.index >= self.assets.items.len) return 0;
        const slot = &self.assets.items[handle.index];
        if (!slot.alive or slot.generation != handle.generation) return 0;
        return slot.ref_count;
    }

    // -------------------------------------------------------------------------
    // Reloading & Hot Reload
    // -------------------------------------------------------------------------

    /// Re-imports an existing asset in place, bumping its version while preserving its handle.
    /// Retired payloads stay valid until `collectGarbage()` or `deinit()`.
    pub fn reload(self: *AssetService, handle: AssetHandle, new_source: []const u8) !void {
        const slot = self.getSlotMut(handle) orelse return error.InvalidAssetHandle;
        const importer = self.resolveImporter(slot.uri) orelse return error.ImporterNotFound;
        const artifact = importer.import_fn(self.allocator, slot.uri, new_source) catch |err| {
            self.event_queue.emit(self.event_bus, .failed, handle, slot.uri, slot.version, @errorName(err));
            return err;
        };
        errdefer {
            self.allocator.free(artifact.kind);
            self.allocator.free(artifact.bytes);
        }

        var replacement_typed: ?*anyopaque = null;
        errdefer if (replacement_typed) |value| slot.typed_destroy.?(self.allocator, value);
        if (slot.typed_value != null and slot.typed_decode != null) {
            replacement_typed = slot.typed_decode.?(self.allocator, artifact.bytes) catch |err| {
                self.event_queue.emit(self.event_bus, .failed, handle, slot.uri, slot.version, @errorName(err));
                return err;
            };
        }

        // Reserve both retirement entries before swapping so a failure cannot leave a buffer
        // owned by both the slot and the retired list (double-free) or free the old payload early.
        try self.retired_allocs.ensureUnusedCapacity(self.allocator, 2);
        if (slot.typed_value != null) try self.retired_typed.ensureUnusedCapacity(self.allocator, 1);
        self.retired_allocs.appendAssumeCapacity(@constCast(slot.kind));
        self.retired_allocs.appendAssumeCapacity(slot.bytes);
        if (slot.typed_value) |old_value| {
            self.retired_typed.appendAssumeCapacity(.{ .value = old_value, .destroy = slot.typed_destroy.? });
            slot.typed_value = replacement_typed;
            replacement_typed = null;
        }
        slot.kind = artifact.kind;
        slot.bytes = artifact.bytes;
        slot.content_hash = std.hash.Wyhash.hash(0, new_source);
        slot.version += 1;
        self.event_queue.emit(self.event_bus, .modified, handle, slot.uri, slot.version, null);
    }

    /// Reloads an already-loaded asset from its `AssetSource` by URI.
    /// Preserves the previous version and emits `.failed` on error; bumps version and
    /// invalidates dependents on success.
    pub fn reloadUri(self: *AssetService, uri: []const u8) !void {
        const parsed = try AssetUri.parse(uri);
        const base_uri = try parsed.formatBase(self.allocator);
        defer self.allocator.free(base_uri);

        const idx = self.uri_to_index.get(base_uri) orelse return error.AssetNotFound;
        const existing_slot = &self.assets.items[idx];
        if (!existing_slot.alive) return error.AssetNotFound;
        const handle: AssetHandle = .{ .index = idx, .generation = existing_slot.generation };

        const source = self.resolveSource(parsed.scheme) orelse {
            self.event_queue.emit(self.event_bus, .failed, handle, base_uri, existing_slot.version, "AssetSourceNotFound");
            return error.AssetSourceNotFound;
        };
        const raw_bytes = source.vtable.read(source.context, self.allocator, parsed.path) catch |err| {
            self.event_queue.emit(self.event_bus, .failed, handle, base_uri, existing_slot.version, @errorName(err));
            return err;
        };
        defer self.allocator.free(raw_bytes);
        const mtime = if (source.vtable.last_modified) |lm| lm(source.context, parsed.path) else null;

        if (self.resolveLoader(base_uri)) |ldr| {
            var arena = std.heap.ArenaAllocator.init(self.allocator);
            defer arena.deinit();

            var ctx = AssetLoadContext{
                .uri = base_uri,
                .scheme = parsed.scheme,
                .path = parsed.path,
                .allocator = self.allocator,
                .temp_allocator = arena.allocator(),
                .loader_context = ldr.context,
                .host_ptr = @ptrCast(self),
                .host_vtable = &host_vtable,
            };

            ldr.vtable.load(&ctx, raw_bytes) catch |err| {
                ctx.rollback();
                self.event_queue.emit(self.event_bus, .failed, handle, base_uri, existing_slot.version, @errorName(err));
                return err;
            };

            try self.swapReloadedLoaderContext(handle, &ctx, std.hash.Wyhash.hash(0, raw_bytes), mtime);
        } else {
            _ = try self.reloadAndInvalidate(handle, raw_bytes);
            if (self.getSlotMut(handle)) |slot| {
                slot.source_last_modified = mtime;
            }
        }
    }

    fn swapReloadedLoaderContext(
        self: *AssetService,
        handle: AssetHandle,
        ctx: *AssetLoadContext,
        source_hash: u64,
        source_mtime: ?i128,
    ) !void {
        const slot = self.getSlotMut(handle) orelse {
            ctx.rollback();
            return error.InvalidAssetHandle;
        };

        const kind_owned = ctx.primary_kind orelse try self.allocator.dupe(u8, "asset/loaded");
        ctx.primary_kind = null;
        errdefer self.allocator.free(kind_owned);

        const bytes_owned = ctx.primary_bytes orelse try self.allocator.dupe(u8, &.{});
        ctx.primary_bytes = null;
        errdefer self.allocator.free(bytes_owned);

        try self.retired_allocs.ensureUnusedCapacity(self.allocator, 2);
        if (slot.typed_value != null) try self.retired_typed.ensureUnusedCapacity(self.allocator, 1);

        self.retired_allocs.appendAssumeCapacity(@constCast(slot.kind));
        self.retired_allocs.appendAssumeCapacity(slot.bytes);
        if (slot.typed_value) |old_val| {
            self.retired_typed.appendAssumeCapacity(.{ .value = old_val, .destroy = slot.typed_destroy.? });
        }

        slot.kind = kind_owned;
        slot.bytes = bytes_owned;
        slot.content_hash = source_hash;
        slot.source_last_modified = source_mtime;
        slot.typed_value = ctx.primary_typed_value;
        slot.typed_type_id = ctx.primary_typed_type_id;
        slot.typed_name = ctx.primary_typed_name;
        slot.typed_decode = ctx.primary_typed_decode;
        slot.typed_destroy = ctx.primary_typed_destroy;
        ctx.primary_typed_value = null;
        ctx.primary_typed_destroy = null;

        for (slot.diagnostics.items) |d| self.allocator.free(d.message);
        slot.diagnostics.clearRetainingCapacity();
        try slot.diagnostics.appendSlice(self.allocator, ctx.diagnostics.items);
        ctx.diagnostics.clearRetainingCapacity();

        for (ctx.staged_dependencies.items) |dep| {
            self.addDependency(handle, dep) catch {};
        }
        try slot.sub_assets.appendSlice(self.allocator, ctx.staged_sub_assets.items);

        slot.version += 1;
        self.event_queue.emit(self.event_bus, .modified, handle, slot.uri, slot.version, null);

        const deps = try self.dependentsOf(self.allocator, handle);
        defer self.allocator.free(deps);
        for (deps) |d| {
            if (self.getSlotMut(d)) |dep_slot| {
                dep_slot.version += 1;
                self.event_queue.emit(self.event_bus, .invalidated, d, dep_slot.uri, dep_slot.version, null);
            }
        }

        ctx.finishCommit();
    }

    /// Polls `AssetSource.last_modified` for all live source-backed assets and reloads any whose
    /// timestamp changed. Failed reloads preserve the previous version and emit `.failed`.
    pub fn pollHotReload(self: *AssetService) !usize {
        var reloaded: usize = 0;
        const count = self.assets.items.len;
        var i: usize = 0;
        while (i < count) : (i += 1) {
            const slot = &self.assets.items[i];
            if (!slot.alive) continue;
            const recorded_mtime = slot.source_last_modified orelse continue;

            const parsed = AssetUri.parse(slot.uri) catch continue;
            if (parsed.label != null) continue;

            const source = self.resolveSource(parsed.scheme) orelse continue;
            const lm_fn = source.vtable.last_modified orelse continue;
            const current_mtime = lm_fn(source.context, parsed.path) orelse continue;

            if (current_mtime != recorded_mtime) {
                const uri_copy = try self.allocator.dupe(u8, slot.uri);
                defer self.allocator.free(uri_copy);
                self.reloadUri(uri_copy) catch continue;
                reloaded += 1;
            }
        }
        return reloaded;
    }

    // -------------------------------------------------------------------------
    // Unloading & Dependency Graph
    // -------------------------------------------------------------------------

    /// Releases an asset, bumps its generation so stale handles are rejected, and queues slot reuse.
    ///
    /// Payloads are retired (not freed) so slices from `getBytes` stay valid until
    /// `collectGarbage()`. Returns false, leaving the asset loaded and unchanged, when the handle
    /// is stale or the bookkeeping memory could not be reserved.
    pub fn unload(self: *AssetService, handle: AssetHandle) bool {
        return self.unloadInternal(handle, true);
    }

    fn unloadInternal(self: *AssetService, handle: AssetHandle, emit_event: bool) bool {
        const slot = self.getSlotMut(handle) orelse return false;
        self.retired_allocs.ensureUnusedCapacity(self.allocator, 2) catch return false;
        if (slot.typed_value != null) self.retired_typed.ensureUnusedCapacity(self.allocator, 1) catch return false;
        self.free_indices.ensureUnusedCapacity(self.allocator, 1) catch return false;

        if (emit_event) {
            self.event_queue.emit(self.event_bus, .removed, handle, slot.uri, slot.version, null);
        }

        slot.dependencies.clearRetainingCapacity();
        slot.sub_assets.clearRetainingCapacity();
        for (slot.diagnostics.items) |d| self.allocator.free(d.message);
        slot.diagnostics.clearRetainingCapacity();

        _ = self.uri_to_index.remove(slot.uri);
        self.allocator.free(slot.uri);
        slot.uri = &.{};
        self.retired_allocs.appendAssumeCapacity(@constCast(slot.kind));
        slot.kind = &.{};
        self.retired_allocs.appendAssumeCapacity(slot.bytes);
        slot.bytes = &.{};
        if (slot.typed_value) |value| self.retired_typed.appendAssumeCapacity(.{ .value = value, .destroy = slot.typed_destroy.? });
        slot.typed_value = null;
        slot.typed_type_id = 0;
        slot.typed_name = null;
        slot.typed_decode = null;
        slot.typed_destroy = null;
        slot.ref_count = 0;
        slot.source_last_modified = null;
        slot.alive = false;
        slot.generation +%= 1;
        if (slot.generation == 0) slot.generation = 1;
        self.free_indices.appendAssumeCapacity(handle.index);
        return true;
    }

    /// Records that `asset` depends on `depends_on` (for example a material on its textures).
    /// Rejects stale handles, self-dependency, duplicates (no-op), and cycles (`DependencyCycle`).
    pub fn addDependency(self: *AssetService, asset: AssetHandle, depends_on: AssetHandle) !void {
        const slot = self.getSlotMut(asset) orelse return error.InvalidAssetHandle;
        if (self.getSlotMut(depends_on) == null) return error.InvalidAssetHandle;
        if (std.meta.eql(asset, depends_on) or self.dependsOn(depends_on, asset)) return error.DependencyCycle;
        for (slot.dependencies.items) |d| {
            if (std.meta.eql(d, depends_on)) return;
        }
        try slot.dependencies.append(self.allocator, depends_on);
    }

    /// Direct dependencies of `asset` (empty for stale handles).
    pub fn dependenciesOf(self: *const AssetService, asset: AssetHandle) []const AssetHandle {
        if (asset.index >= self.assets.items.len) return &.{};
        const slot = &self.assets.items[asset.index];
        if (!slot.alive or slot.generation != asset.generation) return &.{};
        return slot.dependencies.items;
    }

    /// True when `asset` reaches `target` through its (transitive) dependencies.
    pub fn dependsOn(self: *const AssetService, asset: AssetHandle, target: AssetHandle) bool {
        return self.dependsOnDepth(asset, target, self.assets.items.len);
    }

    fn dependsOnDepth(self: *const AssetService, asset: AssetHandle, target: AssetHandle, budget: usize) bool {
        if (budget == 0) return true; // longer than the asset table: only possible with a cycle
        for (self.dependenciesOf(asset)) |d| {
            if (std.meta.eql(d, target) or self.dependsOnDepth(d, target, budget - 1)) return true;
        }
        return false;
    }

    /// Returns every live asset that (transitively) depends on `asset`. Caller frees the slice.
    pub fn dependentsOf(self: *const AssetService, allocator: std.mem.Allocator, asset: AssetHandle) ![]AssetHandle {
        var out: std.ArrayList(AssetHandle) = .empty;
        errdefer out.deinit(allocator);
        for (self.assets.items, 0..) |slot, i| {
            if (!slot.alive) continue;
            const h: AssetHandle = .{ .index = @intCast(i), .generation = slot.generation };
            if (self.dependsOn(h, asset)) try out.append(allocator, h);
        }
        return out.toOwnedSlice(allocator);
    }

    /// Unloads `asset` only when `ref_count == 0` AND no live asset depends on it; returns false
    /// (nothing changes) otherwise, so retained or shared assets are not freed from under users.
    pub fn unloadIfUnreferenced(self: *AssetService, asset: AssetHandle) bool {
        const target_slot = self.getSlotMut(asset) orelse return false;
        if (target_slot.ref_count > 0) return false;
        for (self.assets.items, 0..) |slot, i| {
            if (!slot.alive) continue;
            const h: AssetHandle = .{ .index = @intCast(i), .generation = slot.generation };
            for (slot.dependencies.items) |d| {
                if (std.meta.eql(d, asset) and !std.meta.eql(h, asset)) return false;
            }
        }
        return self.unload(asset);
    }

    /// Reloads `asset` from `new_source` and bumps the version of every transitive dependent so
    /// consumers know to rebuild. Returns the number of dependents invalidated. If the reload
    /// fails nothing is invalidated.
    pub fn reloadAndInvalidate(self: *AssetService, asset: AssetHandle, new_source: []const u8) !usize {
        try self.reload(asset, new_source);
        const deps = try self.dependentsOf(self.allocator, asset);
        defer self.allocator.free(deps);
        for (deps) |d| {
            if (self.getSlotMut(d)) |dep_slot| {
                dep_slot.version += 1;
                self.event_queue.emit(self.event_bus, .invalidated, d, dep_slot.uri, dep_slot.version, null);
            }
        }
        return deps.len;
    }

    // -------------------------------------------------------------------------
    // Cooking & Cooked Loading (`"ZAST"`)
    // -------------------------------------------------------------------------

    /// Processes (if a matching `AssetProcessorDescriptor` is registered) and serializes `handle`
    /// into the `"ZAST"` binary cooked format. Caller owns the returned slice.
    pub fn cookAsset(self: *const AssetService, allocator: std.mem.Allocator, handle: AssetHandle) ![]u8 {
        if (handle.index >= self.assets.items.len) return error.InvalidAssetHandle;
        const slot = &self.assets.items[handle.index];
        if (!slot.alive or slot.generation != handle.generation) return error.InvalidAssetHandle;

        var processed_artifact: ?AssetArtifact = null;
        defer if (processed_artifact) |art| {
            allocator.free(art.kind);
            allocator.free(art.bytes);
        };

        var out_kind: []const u8 = slot.kind;
        var out_bytes: []const u8 = slot.bytes;
        if (self.resolveProcessor(slot.kind)) |proc| {
            const art = try proc.vtable.process(proc.context orelse @ptrFromInt(1), allocator, slot.kind, slot.bytes);
            processed_artifact = art;
            out_kind = art.kind;
            out_bytes = art.bytes;
        }

        var dep_uris = try allocator.alloc([]const u8, slot.dependencies.items.len);
        defer allocator.free(dep_uris);
        var dep_count: usize = 0;
        for (slot.dependencies.items) |dep_h| {
            if (dep_h.index < self.assets.items.len) {
                const dep_slot = &self.assets.items[dep_h.index];
                if (dep_slot.alive and dep_slot.generation == dep_h.generation) {
                    dep_uris[dep_count] = dep_slot.uri;
                    dep_count += 1;
                }
            }
        }

        return CookedAsset.cook(allocator, out_kind, slot.content_hash, dep_uris[0..dep_count], out_bytes);
    }

    /// Deserializes a `"ZAST"` cooked asset buffer and commits it into `AssetService` under `uri`
    /// without requiring an importer or loader.
    pub fn loadCookedBytes(self: *AssetService, uri: []const u8, cooked_bytes: []const u8) !AssetHandle {
        if (self.uri_to_index.get(uri)) |idx| {
            const slot = &self.assets.items[idx];
            if (slot.alive) return .{ .index = idx, .generation = slot.generation };
        }

        const cooked = try CookedAsset.loadCooked(self.allocator, cooked_bytes);
        var kind_moved = false;
        var payload_moved = false;
        errdefer {
            if (!kind_moved) self.allocator.free(cooked.kind);
            if (!payload_moved) self.allocator.free(cooked.payload);
            for (cooked.dependencies) |d| self.allocator.free(d);
            self.allocator.free(cooked.dependencies);
        }

        const artifact = AssetArtifact{
            .kind = cooked.kind,
            .bytes = cooked.payload,
        };
        kind_moved = true;
        payload_moved = true;

        const handle = try self.commitImportedArtifact(uri, artifact, cooked.content_hash);

        for (cooked.dependencies) |dep_uri| {
            if (self.uri_to_index.get(dep_uri)) |dep_idx| {
                const dep_slot = &self.assets.items[dep_idx];
                if (dep_slot.alive) {
                    self.addDependency(handle, .{ .index = dep_idx, .generation = dep_slot.generation }) catch {};
                }
            } else {
                const dep_h = self.loadUri(dep_uri) catch continue;
                self.addDependency(handle, dep_h) catch {};
            }
        }
        for (cooked.dependencies) |d| self.allocator.free(d);
        self.allocator.free(cooked.dependencies);

        if (self.isLoadedWithDependencies(handle)) {
            self.event_queue.emit(self.event_bus, .loaded_with_dependencies, handle, uri, self.getVersion(handle) orelse 1, null);
        }

        return handle;
    }

    // -------------------------------------------------------------------------
    // Queries & Internal Helpers
    // -------------------------------------------------------------------------

    pub fn getBytes(self: *const AssetService, handle: AssetHandle) ?[]const u8 {
        if (handle.index >= self.assets.items.len) return null;
        const slot = &self.assets.items[handle.index];
        if (!slot.alive or slot.generation != handle.generation) return null;
        return slot.bytes;
    }

    pub fn getVersion(self: *const AssetService, handle: AssetHandle) ?u32 {
        if (handle.index >= self.assets.items.len) return null;
        const slot = &self.assets.items[handle.index];
        if (!slot.alive or slot.generation != handle.generation) return null;
        return slot.version;
    }

    fn getSlotMut(self: *AssetService, handle: AssetHandle) ?*AssetSlot {
        if (handle.index >= self.assets.items.len) return null;
        const slot = &self.assets.items[handle.index];
        if (!slot.alive or slot.generation != handle.generation) return null;
        return slot;
    }
};

/// Registers an importer as owned by the plugin currently building in `app`.
/// The importer is removed automatically if that plugin rolls back or stops.
pub fn registerPluginImporter(app: *engine.App, desc: ImporterDescriptor) !void {
    const owner_id = try app.requirePluginRegistrationOwner();
    const service = app.resources.get(AssetService) orelse return error.AssetServiceUnavailable;
    var owned_desc = desc;
    owned_desc.owner_id = owner_id;
    try service.registerImporter(owned_desc);
    errdefer _ = service.unregisterImportersByOwner(owner_id);
    try app.registerPluginCleanup(@ptrCast(service), unregisterOwnedImporters);
}

fn unregisterOwnedImporters(context: *anyopaque, owner_id: u64) void {
    const service: *AssetService = @ptrCast(@alignCast(context));
    _ = service.unregisterImportersByOwner(owner_id);
}

fn buildModule(raw_app: *anyopaque) !void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));
    var service = AssetService.init(app.allocator);
    service.bindEventBus(&app.events);
    try app.resources.insert(AssetService, service);
    const svc = app.resources.get(AssetService).?;

    try app.services.register(.{
        .capability = "engine.assets",
        .major_version = 1,
        .provider_id = "official.assets.default",
        .owner_id = MODULE_OWNER_ID,
        .exclusive = true,
        .api_ptr = svc,
        .api_size = @sizeOf(AssetService),
    });
}

fn stopModule(raw_app: *anyopaque) void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));
    _ = app.services.unregisterByOwner(MODULE_OWNER_ID);
    _ = app.resources.remove(AssetService);
}

pub fn module() engine.Module {
    return .{
        .descriptor = .{
            .id = "official.assets",
            .version = "0.3.0",
            .provides_capabilities = &.{"engine.assets/1"},
        },
        .build = buildModule,
        .stop = stopModule,
    };
}
