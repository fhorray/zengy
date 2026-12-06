//! Typed UI data bindings (recursion-guarded two-way sync) and virtualized grid windowing.

const std = @import("std");
const ui_core = @import("ui_core.zig");

/// Callback invoked when a subscribed binding key changes.
pub const BindingListenerFn = *const fn (ctx: ?*anyopaque, key: []const u8, value: BindingValue) void;

/// Subscription record linking a binding key to a UI node listener.
pub const Subscription = struct {
    key: []const u8,
    node_id: ui_core.UiNodeId,
    cb: BindingListenerFn,
    ctx: ?*anyopaque,
};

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

    /// Maximum nested `setAndNotify` call depth before reentrant notifications are suppressed.
    pub const max_notify_depth: u32 = 16;

    allocator: std.mem.Allocator,
    entries: std.StringHashMapUnmanaged(Entry) = .empty,
    subscriptions: std.ArrayList(Subscription) = .empty,
    notify_depth: u32 = 0,

    /// Initializes an empty `BindingStore`.
    pub fn init(allocator: std.mem.Allocator) BindingStore {
        return .{ .allocator = allocator };
    }

    /// Frees all binding keys, owned string values, and subscription keys.
    pub fn deinit(self: *BindingStore) void {
        var it = self.entries.iterator();
        while (it.next()) |kv| {
            self.allocator.free(kv.key_ptr.*);
            if (kv.value_ptr.value == .text_) {
                self.allocator.free(kv.value_ptr.value.text_);
            }
        }
        self.entries.deinit(self.allocator);
        for (self.subscriptions.items) |sub| {
            self.allocator.free(sub.key);
        }
        self.subscriptions.deinit(self.allocator);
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

    /// Subscribes `node_id` to notifications for `key`.
    pub fn subscribe(
        self: *BindingStore,
        key: []const u8,
        node_id: ui_core.UiNodeId,
        cb: BindingListenerFn,
        ctx: ?*anyopaque,
    ) !void {
        const key_copy = try self.allocator.dupe(u8, key);
        errdefer self.allocator.free(key_copy);
        try self.subscriptions.append(self.allocator, .{
            .key = key_copy,
            .node_id = node_id,
            .cb = cb,
            .ctx = ctx,
        });
    }

    /// Removes all subscriptions associated with `node_id`.
    pub fn unsubscribeNode(self: *BindingStore, node_id: ui_core.UiNodeId) void {
        var i: usize = self.subscriptions.items.len;
        while (i > 0) {
            i -= 1;
            if (self.subscriptions.items[i].node_id == node_id) {
                self.allocator.free(self.subscriptions.items[i].key);
                _ = self.subscriptions.swapRemove(i);
            }
        }
    }

    /// Invokes all active subscriptions whose keys currently have a value.
    pub fn notifyAll(self: *const BindingStore) void {
        for (self.subscriptions.items) |sub| {
            if (self.get(sub.key)) |val| {
                sub.cb(sub.ctx, sub.key, val);
            }
        }
    }

    /// Sets `key` to `value` and notifies matching subscribers if the value changed.
    /// Suppresses same-key reentrancy and caps nested cross-key notifications at `max_notify_depth`.
    pub fn setAndNotify(self: *BindingStore, key: []const u8, value: BindingValue) !void {
        if (self.notify_depth >= max_notify_depth) return;
        if (try self.set(key, value)) {
            const entry = self.entries.getPtr(key) orelse return;
            entry.updating = true;
            defer if (self.entries.getPtr(key)) |e| {
                e.updating = false;
            };

            self.notify_depth += 1;
            defer self.notify_depth -= 1;

            const val = entry.value;
            var targets: std.ArrayList(struct { cb: BindingListenerFn, ctx: ?*anyopaque }) = .empty;
            defer targets.deinit(self.allocator);
            for (self.subscriptions.items) |sub| {
                if (std.mem.eql(u8, sub.key, key)) {
                    try targets.append(self.allocator, .{ .cb = sub.cb, .ctx = sub.ctx });
                }
            }
            for (targets.items) |t| {
                t.cb(t.ctx, key, val);
            }
        }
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

    /// Adjusts `current_scroll_y` so that `item_index` is visible within `viewport_height`.
    pub fn ensureVisible(
        item_index: usize,
        columns: usize,
        row_height: f32,
        current_scroll_y: f32,
        viewport_height: f32,
    ) f32 {
        const cols: usize = @max(@as(usize, 1), columns);
        const rh: f32 = if (std.math.isFinite(row_height) and row_height > 1.0) row_height else 1.0;
        const safe_scroll: f32 = if (std.math.isFinite(current_scroll_y)) @max(@as(f32, 0.0), current_scroll_y) else 0.0;
        if (!std.math.isFinite(viewport_height) or viewport_height <= 0.0) return safe_scroll;

        const row: usize = item_index / cols;
        const item_top: f32 = @as(f32, @floatFromInt(row)) * rh;
        const item_bottom: f32 = item_top + rh;

        if (item_top < safe_scroll) {
            return item_top;
        }
        if (item_bottom > safe_scroll + viewport_height) {
            return @max(@as(f32, 0.0), item_bottom - viewport_height);
        }
        return safe_scroll;
    }
};
