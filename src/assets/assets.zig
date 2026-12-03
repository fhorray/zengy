//! Optional Asset Management & Importer Package (`official.assets`).
//!
//! Provides `AssetService` (`engine.assets/1`) as an optional `engine.Module`
//! without adding any asset-format or filesystem coupling to `src/core/`.
//!
//! Features:
//! - URI-based asset resolution (`project://`, `engine://`, `package://`).
//! - Extensible `ImporterDescriptor` registry with extension matching and priority selection.
//! - Generational `AssetHandle` (never exposes raw internal pointers across plugins).
//! - Content-addressed / URI deduplication cache and safe `reload()` swap.

const std = @import("std");
const engine = @import("engine");

/// Owner ID used when registering asset services and default importers.
pub const MODULE_OWNER_ID: u64 = 2006;

/// Opaque generational handle to a loaded asset artifact.
pub const AssetHandle = packed struct(u64) {
    index: u32,
    generation: u32,
};

/// Decoded asset payload produced by an importer.
pub const AssetArtifact = struct {
    kind: []const u8,
    bytes: []u8,
    /// Optional allocator used by async import results that may be discarded by their handle.
    owner: ?std.mem.Allocator = null,
};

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

/// Lifecycle state of an asynchronous importer request.
pub const AssetRequestState = enum { loading, ready, loaded, failed, cancelled };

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

fn destroyAsyncArtifact(pool_allocator: std.mem.Allocator, artifact: *AssetArtifact) void {
    const allocator = artifact.owner orelse pool_allocator;
    allocator.free(artifact.kind);
    allocator.free(artifact.bytes);
    artifact.* = undefined;
}

/// Import request whose output can be polled and committed on the caller thread.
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

    /// Requests cooperative cancellation from the importer task.
    pub fn cancel(self: *AssetRequest) bool {
        if (self.state_cache != null) return false;
        return self.task.cancel();
    }

    /// Commits a finished import into the asset cache; null means it is still loading.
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
        const handle = self.service.commitImportedArtifact(self.uri, artifact, self.source_hash) catch |err| {
            self.state_cache = .failed;
            try self.task.deinit();
            return err;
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
    /// Assets this one was built from (e.g. a material's textures); see `addDependency`.
    dependencies: std.ArrayList(AssetHandle) = .empty,
    typed_value: ?*anyopaque = null,
    typed_type_id: u64 = 0,
    typed_name: ?[]const u8 = null,
    typed_decode: ?*const fn (std.mem.Allocator, []const u8) anyerror!*anyopaque = null,
    typed_destroy: ?*const fn (std.mem.Allocator, *anyopaque) void = null,
};

pub fn TypedAssetHandle(comptime T: type) type {
    return struct {
        raw: AssetHandle,
        pub fn get(self: @This(), service: *const AssetService) ?*const T {
            return service.getTyped(T, self.raw);
        }
    };
}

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

/// Optional asset registry, importer resolver, and artifact cache.
pub const AssetService = struct {
    allocator: std.mem.Allocator,
    importers: std.ArrayList(ImporterDescriptor),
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
            .assets = .empty,
            .free_indices = .empty,
            .retired_allocs = .empty,
            .uri_to_index = .empty,
            .pending_imports = .empty,
            .owner_task_groups = .empty,
        };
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
        }
        for (self.assets.items) |*slot| slot.dependencies.deinit(self.allocator);
        self.assets.deinit(self.allocator);
        self.free_indices.deinit(self.allocator);
        for (self.importers.items) |imp| {
            self.allocator.free(imp.id);
            self.allocator.free(imp.extension);
        }
        self.importers.deinit(self.allocator);
        self.uri_to_index.deinit(self.allocator);
        var pending = self.pending_imports.keyIterator();
        while (pending.next()) |uri| self.allocator.free(uri.*);
        self.pending_imports.deinit(self.allocator);
        self.owner_task_groups.deinit(self.allocator);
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
        var best: ?ImporterDescriptor = null;
        for (self.importers.items) |imp| {
            if (uri.len >= imp.extension.len and
                std.ascii.eqlIgnoreCase(uri[uri.len - imp.extension.len ..], imp.extension))
            {
                if (best == null or imp.priority > best.?.priority) {
                    best = imp;
                }
            }
        }
        return best;
    }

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
        return .{ .allocator = self.allocator, .service = self, .uri = request_uri, .source_hash = std.hash.Wyhash.hash(0, raw_source), .task = task, .pending_token = token, .owner_identity = owner_identity };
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
            slot.* = .{ .uri = uri_copy, .kind = pending.kind, .bytes = pending.bytes, .content_hash = source_hash, .version = 1, .generation = gen, .alive = true, .dependencies = slot.dependencies };
            pending = undefined;
            return .{ .index = reused_idx, .generation = gen };
        }
        const idx: u32 = @intCast(self.assets.items.len);
        self.assets.appendAssumeCapacity(.{ .uri = uri_copy, .kind = pending.kind, .bytes = pending.bytes, .content_hash = source_hash, .version = 1, .generation = 1, .alive = true });
        self.uri_to_index.putAssumeCapacity(uri_copy, idx);
        pending = undefined;
        return .{ .index = idx, .generation = 1 };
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

    /// Re-imports an existing asset in place, bumping its version while preserving its handle.
    /// Retired payloads stay valid until `collectGarbage()` or `deinit()`.
    pub fn reload(self: *AssetService, handle: AssetHandle, new_source: []const u8) !void {
        const slot = self.getSlotMut(handle) orelse return error.InvalidAssetHandle;
        const importer = self.resolveImporter(slot.uri) orelse return error.ImporterNotFound;
        const artifact = try importer.import_fn(self.allocator, slot.uri, new_source);
        errdefer {
            self.allocator.free(artifact.kind);
            self.allocator.free(artifact.bytes);
        }

        var replacement_typed: ?*anyopaque = null;
        errdefer if (replacement_typed) |value| slot.typed_destroy.?(self.allocator, value);
        if (slot.typed_value != null) replacement_typed = try slot.typed_decode.?(self.allocator, artifact.bytes);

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
    }

    /// Releases an asset, bumps its generation so stale handles are rejected, and queues slot reuse.
    ///
    /// Payloads are retired (not freed) so slices from `getBytes` stay valid until
    /// `collectGarbage()`. Returns false, leaving the asset loaded and unchanged, when the handle
    /// is stale or the bookkeeping memory could not be reserved.
    pub fn unload(self: *AssetService, handle: AssetHandle) bool {
        const slot = self.getSlotMut(handle) orelse return false;
        self.retired_allocs.ensureUnusedCapacity(self.allocator, 2) catch return false;
        if (slot.typed_value != null) self.retired_typed.ensureUnusedCapacity(self.allocator, 1) catch return false;
        self.free_indices.ensureUnusedCapacity(self.allocator, 1) catch return false;

        slot.dependencies.clearRetainingCapacity();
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

    /// Unloads `asset` only when no live asset depends on it; returns false (nothing changes)
    /// otherwise, so shared textures are not freed from under their users.
    pub fn unloadIfUnreferenced(self: *AssetService, asset: AssetHandle) bool {
        if (self.getSlotMut(asset) == null) return false;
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
        for (deps) |d| self.getSlotMut(d).?.version += 1;
        return deps.len;
    }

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
    try app.resources.insert(AssetService, AssetService.init(app.allocator));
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
            .version = "0.2.0",
            .provides_capabilities = &.{"engine.assets/1"},
        },
        .build = buildModule,
        .stop = stopModule,
    };
}
