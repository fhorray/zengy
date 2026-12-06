//! Generational font handle registry and metric scaling helpers (`ui_core.fonts`).

const std = @import("std");

/// Generational handle referencing a registered font descriptor.
pub const FontHandle = packed struct(u64) {
    /// Slot index inside `FontRegistry`.
    index: u32,
    /// Generation counter used to detect stale handles.
    generation: u32,
};

/// Metadata describing a logical font family and its baseline metrics.
pub const FontDescriptor = struct {
    /// Human-readable font family or asset identifier.
    name: []const u8,
    /// Baseline pixel size at `1.0` scale.
    base_px: f32 = 16.0,
    /// Default line-height multiplier relative to `base_px`.
    line_height: f32 = 1.25,
};

const FontEntry = struct {
    name_owned: []u8,
    base_px: f32,
    line_height: f32,
    generation: u32,
};

/// Registry mapping `FontHandle` values to `FontDescriptor` metadata.
pub const FontRegistry = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(FontEntry) = .empty,

    /// Initializes an empty `FontRegistry`.
    pub fn init(allocator: std.mem.Allocator) FontRegistry {
        return .{ .allocator = allocator };
    }

    /// Releases all owned font names and registry storage.
    pub fn deinit(self: *FontRegistry) void {
        for (self.entries.items) |entry| {
            self.allocator.free(entry.name_owned);
        }
        self.entries.deinit(self.allocator);
    }

    /// Registers a font descriptor and returns its generational `FontHandle`.
    pub fn register(self: *FontRegistry, desc: FontDescriptor) !FontHandle {
        const name_owned = try self.allocator.dupe(u8, desc.name);
        errdefer self.allocator.free(name_owned);

        const idx: u32 = @intCast(self.entries.items.len);
        const gen: u32 = 1;
        try self.entries.append(self.allocator, .{
            .name_owned = name_owned,
            .base_px = if (desc.base_px > 0.0) desc.base_px else 16.0,
            .line_height = if (desc.line_height > 0.0) desc.line_height else 1.25,
            .generation = gen,
        });
        return .{ .index = idx, .generation = gen };
    }

    /// Resolves `handle` to its `FontDescriptor`, or `null` if invalid or stale.
    pub fn resolve(self: *const FontRegistry, handle: FontHandle) ?FontDescriptor {
        if (handle.index >= self.entries.items.len) return null;
        const entry = self.entries.items[handle.index];
        if (entry.generation != handle.generation) return null;
        return .{
            .name = entry.name_owned,
            .base_px = entry.base_px,
            .line_height = entry.line_height,
        };
    }

    /// Resolves a font slot by raw `index` (e.g. `UiStyle.font_id`), or `null` if out of range.
    pub fn resolveByIndex(self: *const FontRegistry, index: u32) ?FontDescriptor {
        if (index >= self.entries.items.len) return null;
        const entry = self.entries.items[index];
        return .{
            .name = entry.name_owned,
            .base_px = entry.base_px,
            .line_height = entry.line_height,
        };
    }

    /// Computes the scale factor for `font_size_px` relative to the font's `base_px`,
    /// falling back to `font_size_px / 16.0` when `handle` is not found.
    pub fn scaleFor(self: *const FontRegistry, handle: FontHandle, font_size_px: f32) f32 {
        const base = if (self.resolve(handle)) |desc| desc.base_px else 16.0;
        if (base <= 0.0 or font_size_px <= 0.0) return 1.0;
        return font_size_px / base;
    }

    /// Computes the scale factor for `font_size_px` using a raw font slot `index`,
    /// falling back to `font_size_px / 16.0` when `index` is not found.
    pub fn scaleForIndex(self: *const FontRegistry, index: u32, font_size_px: f32) f32 {
        const base = if (self.resolveByIndex(index)) |desc| desc.base_px else 16.0;
        if (base <= 0.0 or font_size_px <= 0.0) return 1.0;
        return font_size_px / base;
    }
};
