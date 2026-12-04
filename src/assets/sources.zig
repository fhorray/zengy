//! Asset Sources & URI Parsing (`src/assets/sources.zig`).
//!
//! Provides:
//! - `AssetUri`: parses `scheme://path#label` with default `project` scheme and optional sub-asset label.
//! - `AssetSourceVTable` & `AssetSourceDescriptor`: extensible source abstraction (`memory://`, `project://`, etc.).
//! - `MemoryAssetSource`: deterministic in-memory asset source for tests, embedded assets, and virtual files.
//! - `FilesystemAssetSource`: `std.Io.Dir`-backed filesystem source with path traversal rejection (`..`).

const std = @import("std");

/// Parsed representation of an asset URI (`scheme://path#label`).
pub const AssetUri = struct {
    scheme: []const u8,
    path: []const u8,
    label: ?[]const u8 = null,

    /// Default scheme used when `scheme://` is omitted from a URI.
    pub const default_scheme = "project";

    /// Parses `scheme://path#label`. When `scheme://` is omitted, `scheme` defaults to `"project"`.
    /// Rejects empty paths, empty schemes before `://`, and empty `#` fragments.
    pub fn parse(uri: []const u8) error{InvalidAssetUri}!AssetUri {
        if (uri.len == 0) return error.InvalidAssetUri;

        var scheme: []const u8 = default_scheme;
        var rest: []const u8 = uri;

        if (std.mem.indexOf(u8, uri, "://")) |sep_idx| {
            if (sep_idx == 0) return error.InvalidAssetUri;
            const candidate_scheme = uri[0..sep_idx];
            for (candidate_scheme) |c| {
                if (c == '/' or c == '\\' or c == '#' or std.ascii.isWhitespace(c)) {
                    return error.InvalidAssetUri;
                }
            }
            scheme = candidate_scheme;
            rest = uri[sep_idx + 3 ..];
        }

        if (rest.len == 0) return error.InvalidAssetUri;

        var path: []const u8 = rest;
        var label: ?[]const u8 = null;
        if (std.mem.indexOfScalar(u8, rest, '#')) |hash_idx| {
            path = rest[0..hash_idx];
            const frag = rest[hash_idx + 1 ..];
            if (frag.len == 0) return error.InvalidAssetUri;
            label = frag;
        }

        if (path.len == 0) return error.InvalidAssetUri;

        return .{
            .scheme = scheme,
            .path = path,
            .label = label,
        };
    }

    /// Formats `scheme://path` (without `#label`) into `allocator`.
    pub fn formatBase(self: AssetUri, allocator: std.mem.Allocator) ![]u8 {
        return std.fmt.allocPrint(allocator, "{s}://{s}", .{ self.scheme, self.path });
    }
};

/// Virtual table implemented by asset source backends.
pub const AssetSourceVTable = struct {
    read: *const fn (ctx: *anyopaque, allocator: std.mem.Allocator, path: []const u8) anyerror![]u8,
    last_modified: ?*const fn (ctx: *anyopaque, path: []const u8) ?i128 = null,
    exists: ?*const fn (ctx: *anyopaque, path: []const u8) bool = null,
};

/// Registration descriptor for a scheme-backed asset source.
pub const AssetSourceDescriptor = struct {
    id: []const u8,
    scheme: []const u8,
    priority: u32 = 100,
    owner_id: u64 = 0,
    vtable: *const AssetSourceVTable,
    context: *anyopaque,
};

/// Registry of `AssetSourceDescriptor` entries with priority resolution and per-owner cleanup.
pub const SourceRegistry = struct {
    allocator: std.mem.Allocator,
    sources: std.ArrayList(AssetSourceDescriptor) = .empty,

    pub fn init(allocator: std.mem.Allocator) SourceRegistry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *SourceRegistry) void {
        for (self.sources.items) |src| {
            self.allocator.free(src.id);
            self.allocator.free(src.scheme);
        }
        self.sources.deinit(self.allocator);
    }

    /// Registers an asset source for a URI scheme (e.g. `"project"`, `"memory"`, `"engine"`).
    pub fn registerSource(self: *SourceRegistry, desc: AssetSourceDescriptor) !void {
        const id_copy = try self.allocator.dupe(u8, desc.id);
        errdefer self.allocator.free(id_copy);
        const scheme_copy = try self.allocator.dupe(u8, desc.scheme);
        errdefer self.allocator.free(scheme_copy);

        try self.sources.append(self.allocator, .{
            .id = id_copy,
            .scheme = scheme_copy,
            .priority = desc.priority,
            .owner_id = desc.owner_id,
            .vtable = desc.vtable,
            .context = desc.context,
        });
    }

    /// Unregisters all sources owned by `owner_id`.
    pub fn unregisterSourcesByOwner(self: *SourceRegistry, owner_id: u64) usize {
        var removed: usize = 0;
        var i: usize = 0;
        while (i < self.sources.items.len) {
            if (self.sources.items[i].owner_id == owner_id) {
                const src = self.sources.orderedRemove(i);
                self.allocator.free(src.id);
                self.allocator.free(src.scheme);
                removed += 1;
            } else {
                i += 1;
            }
        }
        return removed;
    }

    /// Resolves the highest-priority source matching `scheme` (case-insensitive).
    pub fn resolveSource(self: *const SourceRegistry, scheme: []const u8) ?AssetSourceDescriptor {
        var best: ?AssetSourceDescriptor = null;
        for (self.sources.items) |src| {
            if (std.ascii.eqlIgnoreCase(src.scheme, scheme)) {
                if (best == null or src.priority > best.?.priority) {
                    best = src;
                }
            }
        }
        return best;
    }
};

/// In-memory asset source suitable for `memory://` URIs, virtual assets, and deterministic tests.
pub const MemoryAssetSource = struct {
    const Entry = struct {
        bytes: []u8,
        modified_ns: i128,
    };

    allocator: std.mem.Allocator,
    entries: std.StringHashMapUnmanaged(Entry) = .empty,
    next_timestamp: i128 = 1,

    pub fn init(allocator: std.mem.Allocator) MemoryAssetSource {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *MemoryAssetSource) void {
        var it = self.entries.iterator();
        while (it.next()) |kv| {
            self.allocator.free(kv.key_ptr.*);
            self.allocator.free(kv.value_ptr.bytes);
        }
        self.entries.deinit(self.allocator);
    }

    /// Inserts or updates a virtual file, advancing its monotonic modification timestamp.
    pub fn put(self: *MemoryAssetSource, path: []const u8, bytes: []const u8) !void {
        const ts = self.next_timestamp;
        self.next_timestamp += 1;
        try self.putWithTimestamp(path, bytes, ts);
    }

    /// Inserts or updates a virtual file with an explicit modification timestamp.
    pub fn putWithTimestamp(self: *MemoryAssetSource, path: []const u8, bytes: []const u8, modified_ns: i128) !void {
        const bytes_copy = try self.allocator.dupe(u8, bytes);
        errdefer self.allocator.free(bytes_copy);

        if (self.entries.getPtr(path)) |existing| {
            self.allocator.free(existing.bytes);
            existing.bytes = bytes_copy;
            existing.modified_ns = modified_ns;
            return;
        }

        const key_copy = try self.allocator.dupe(u8, path);
        errdefer self.allocator.free(key_copy);
        try self.entries.put(self.allocator, key_copy, .{
            .bytes = bytes_copy,
            .modified_ns = modified_ns,
        });
    }

    /// Removes a virtual file from memory.
    pub fn remove(self: *MemoryAssetSource, path: []const u8) bool {
        if (self.entries.fetchRemove(path)) |kv| {
            self.allocator.free(kv.key);
            self.allocator.free(kv.value.bytes);
            return true;
        }
        return false;
    }

    /// Returns an `AssetSourceDescriptor` backed by this `MemoryAssetSource`.
    pub fn descriptor(self: *MemoryAssetSource, id: []const u8, scheme: []const u8, priority: u32, owner_id: u64) AssetSourceDescriptor {
        return .{
            .id = id,
            .scheme = scheme,
            .priority = priority,
            .owner_id = owner_id,
            .vtable = &vtable,
            .context = @ptrCast(self),
        };
    }

    pub const vtable = AssetSourceVTable{
        .read = readImpl,
        .last_modified = lastModifiedImpl,
        .exists = existsImpl,
    };

    fn readImpl(ctx: *anyopaque, allocator: std.mem.Allocator, path: []const u8) anyerror![]u8 {
        const self: *MemoryAssetSource = @ptrCast(@alignCast(ctx));
        const entry = self.entries.get(path) orelse return error.AssetNotFound;
        return allocator.dupe(u8, entry.bytes);
    }

    fn lastModifiedImpl(ctx: *anyopaque, path: []const u8) ?i128 {
        const self: *MemoryAssetSource = @ptrCast(@alignCast(ctx));
        const entry = self.entries.get(path) orelse return null;
        return entry.modified_ns;
    }

    fn existsImpl(ctx: *anyopaque, path: []const u8) bool {
        const self: *MemoryAssetSource = @ptrCast(@alignCast(ctx));
        return self.entries.contains(path);
    }
};

/// Filesystem-backed asset source using `std.Io.Dir`, enforcing safe relative paths
/// and rejecting directory traversal (`..`) or absolute paths.
pub const FilesystemAssetSource = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    root_path: []const u8,
    max_file_bytes: usize = 64 * 1024 * 1024,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, root_path: []const u8) !FilesystemAssetSource {
        const root_copy = try allocator.dupe(u8, root_path);
        return .{
            .allocator = allocator,
            .io = io,
            .root_path = root_copy,
        };
    }

    pub fn deinit(self: *FilesystemAssetSource) void {
        self.allocator.free(self.root_path);
        self.* = undefined;
    }

    /// Validates and normalizes a relative asset path, rejecting `..` traversal,
    /// leading slashes, Windows drive prefixes, and NUL bytes.
    pub fn normalizeRelativePath(allocator: std.mem.Allocator, rel_path: []const u8) ![]u8 {
        if (rel_path.len == 0) return error.InvalidAssetPath;
        if (rel_path[0] == '/' or rel_path[0] == '\\') return error.PathTraversalRejected;
        if (rel_path.len >= 2 and std.ascii.isAlphabetic(rel_path[0]) and rel_path[1] == ':') {
            return error.PathTraversalRejected;
        }
        if (std.mem.indexOfScalar(u8, rel_path, 0) != null) return error.InvalidAssetPath;

        var segments: std.ArrayList([]const u8) = .empty;
        defer segments.deinit(allocator);

        var start: usize = 0;
        var i: usize = 0;
        while (i <= rel_path.len) : (i += 1) {
            if (i == rel_path.len or rel_path[i] == '/' or rel_path[i] == '\\') {
                const seg = rel_path[start..i];
                start = i + 1;
                if (seg.len == 0 or std.mem.eql(u8, seg, ".")) continue;
                if (std.mem.eql(u8, seg, "..")) return error.PathTraversalRejected;
                try segments.append(allocator, seg);
            }
        }

        if (segments.items.len == 0) return error.InvalidAssetPath;

        var total_len: usize = segments.items.len - 1;
        for (segments.items) |seg| total_len += seg.len;

        const out = try allocator.alloc(u8, total_len);
        var cursor: usize = 0;
        for (segments.items, 0..) |seg, idx| {
            if (idx > 0) {
                out[cursor] = '/';
                cursor += 1;
            }
            @memcpy(out[cursor .. cursor + seg.len], seg);
            cursor += seg.len;
        }
        return out;
    }

    fn resolveFullPath(self: *const FilesystemAssetSource, allocator: std.mem.Allocator, rel_path: []const u8) ![]u8 {
        const clean_rel = try normalizeRelativePath(allocator, rel_path);
        defer allocator.free(clean_rel);

        if (self.root_path.len == 0 or std.mem.eql(u8, self.root_path, ".")) {
            return allocator.dupe(u8, clean_rel);
        }
        const trimmed_root = std.mem.trimEnd(u8, self.root_path, "/\\");
        if (trimmed_root.len == 0) {
            return std.fmt.allocPrint(allocator, "/{s}", .{clean_rel});
        }
        return std.fmt.allocPrint(allocator, "{s}/{s}", .{ trimmed_root, clean_rel });
    }

    /// Returns an `AssetSourceDescriptor` backed by this `FilesystemAssetSource`.
    pub fn descriptor(self: *FilesystemAssetSource, id: []const u8, scheme: []const u8, priority: u32, owner_id: u64) AssetSourceDescriptor {
        return .{
            .id = id,
            .scheme = scheme,
            .priority = priority,
            .owner_id = owner_id,
            .vtable = &vtable,
            .context = @ptrCast(self),
        };
    }

    pub const vtable = AssetSourceVTable{
        .read = readImpl,
        .last_modified = lastModifiedImpl,
        .exists = existsImpl,
    };

    fn readImpl(ctx: *anyopaque, allocator: std.mem.Allocator, path: []const u8) anyerror![]u8 {
        const self: *FilesystemAssetSource = @ptrCast(@alignCast(ctx));
        const full_path = try self.resolveFullPath(allocator, path);
        defer allocator.free(full_path);
        return std.Io.Dir.cwd().readFileAlloc(self.io, full_path, allocator, .limited(self.max_file_bytes));
    }

    fn lastModifiedImpl(ctx: *anyopaque, path: []const u8) ?i128 {
        const self: *FilesystemAssetSource = @ptrCast(@alignCast(ctx));
        const full_path = self.resolveFullPath(self.allocator, path) catch return null;
        defer self.allocator.free(full_path);
        const stat = std.Io.Dir.cwd().statFile(self.io, full_path, .{}) catch return null;
        return @as(i128, stat.mtime.nanoseconds);
    }

    fn existsImpl(ctx: *anyopaque, path: []const u8) bool {
        const self: *FilesystemAssetSource = @ptrCast(@alignCast(ctx));
        const full_path = self.resolveFullPath(self.allocator, path) catch return false;
        defer self.allocator.free(full_path);
        std.Io.Dir.cwd().access(self.io, full_path, .{}) catch return false;
        return true;
    }
};
