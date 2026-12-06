//! Typed UI data bindings (recursion-guarded two-way sync) and virtualized grid windowing.

const std = @import("std");

/// Typed value stored in `BindingStore`.
pub const BindingValue = union(enum) {
    bool_: bool,
    int_: i64,
    float_: f32,
    text_: []const u8,
};

/// Change-driven typed binding store with recursion guard for two-way UI controls.
pub const BindingStore = struct {
    const Entry = struct {
        value: BindingValue,
        revision: u64 = 1,
        updating: bool = false,
    };

    allocator: std.mem.Allocator,
    entries: std.StringHashMapUnmanaged(Entry) = .empty,

    /// Initializes an empty `BindingStore`.
    pub fn init(allocator: std.mem.Allocator) BindingStore {
        return .{ .allocator = allocator };
    }

    /// Frees all binding keys and owned string values.
    pub fn deinit(self: *BindingStore) void {
        var it = self.entries.iterator();
        while (it.next()) |kv| {
            self.allocator.free(kv.key_ptr.*);
            if (kv.value_ptr.value == .text_) {
                self.allocator.free(kv.value_ptr.value.text_);
            }
        }
        self.entries.deinit(self.allocator);
    }

    /// Sets a binding value; returns `false` if suppressed by two-way recursion guard or unchanged.
    pub fn set(self: *BindingStore, key: []const u8, value: BindingValue) !bool {
        if (self.entries.getPtr(key)) |e| {
            if (e.updating) return false;
            e.updating = true;
            defer e.updating = false;

            if (valuesEqual(e.value, value)) return false;
            const new_val: BindingValue = if (value == .text_)
                .{ .text_ = try self.allocator.dupe(u8, value.text_) }
            else
                value;
            if (e.value == .text_) self.allocator.free(e.value.text_);
            e.value = new_val;
            e.revision += 1;
            return true;
        }
        const key_copy = try self.allocator.dupe(u8, key);
        errdefer self.allocator.free(key_copy);
        const stored: BindingValue = if (value == .text_) .{ .text_ = try self.allocator.dupe(u8, value.text_) } else value;
        errdefer if (stored == .text_) self.allocator.free(stored.text_);
        try self.entries.put(self.allocator, key_copy, .{ .value = stored, .revision = 1 });
        return true;
    }

    /// Reads the current `BindingValue` for `key`, if present.
    pub fn get(self: *const BindingStore, key: []const u8) ?BindingValue {
        const e = self.entries.get(key) orelse return null;
        return e.value;
    }

    /// Reads the monotonic revision counter for `key` (`0` when absent).
    pub fn revision(self: *const BindingStore, key: []const u8) u64 {
        const e = self.entries.get(key) orelse return 0;
        return e.revision;
    }

    fn valuesEqual(a: BindingValue, b: BindingValue) bool {
        if (@as(std.meta.Tag(BindingValue), a) != @as(std.meta.Tag(BindingValue), b)) return false;
        return switch (a) {
            .bool_ => |va| va == b.bool_,
            .int_ => |va| va == b.int_,
            .float_ => |va| va == b.float_,
            .text_ => |va| std.mem.eql(u8, va, b.text_),
        };
    }
};

/// Computes the bounded visible index slice `[start_index, end_index)` for virtualized lists/grids.
pub const VirtualGridWindow = struct {
    start_index: usize = 0,
    end_index: usize = 0,
    total_content_height: f32 = 0,

    /// Calculates visible rows/items inside `viewport_height` without instantiating off-screen widgets.
    pub fn compute(
        total_items: usize,
        columns: u16,
        row_height: f32,
        scroll_y: f32,
        viewport_height: f32,
        overscan_rows: usize,
    ) VirtualGridWindow {
        const cols: usize = @max(@as(usize, 1), @as(usize, columns));
        const rh: f32 = if (std.math.isFinite(row_height) and row_height > 1.0) row_height else 1.0;
        const total_rows = (total_items + cols - 1) / cols;
        const total_h = @as(f32, @floatFromInt(total_rows)) * rh;
        if (total_items == 0 or !std.math.isFinite(viewport_height) or viewport_height <= 0.0) {
            return .{ .start_index = 0, .end_index = 0, .total_content_height = total_h };
        }

        const safe_scroll = if (std.math.isFinite(scroll_y)) scroll_y else 0.0;
        const clamped_scroll = std.math.clamp(safe_scroll, 0.0, @max(@as(f32, 0.0), total_h - viewport_height));
        const first_vis_row: usize = @intFromFloat(@floor(clamped_scroll / rh));
        const last_vis_row_excl: usize = @intFromFloat(@ceil((clamped_scroll + viewport_height) / rh));

        const start_row = if (first_vis_row > overscan_rows) first_vis_row - overscan_rows else 0;
        const end_row = @min(total_rows, last_vis_row_excl + overscan_rows);
        return .{
            .start_index = @min(total_items, start_row * cols),
            .end_index = @min(total_items, end_row * cols),
            .total_content_height = total_h,
        };
    }
};
