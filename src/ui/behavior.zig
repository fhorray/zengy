//! Extensible Custom Behavior API (`ui_core.behavior`).
//!
//! Allows external packages and application code to attach typed, stateful
//! behaviors (measure, arrange, event, update, paint, unmount) to any
//! `UiNodeId` without modifying closed core enums.

const std = @import("std");
const graphics = @import("graphics");
const ui_core = @import("ui_core.zig");

/// Measured preferred dimensions returned by a behavior's `measure` callback.
pub const MeasureResult = struct {
    /// Preferred width in logical UI coordinates.
    width: f32,
    /// Preferred height in logical UI coordinates.
    height: f32,
};

/// Type-erased virtual function table for a custom node behavior.
pub const BehaviorVTable = struct {
    /// Optional cleanup callback invoked exactly once when the behavior is detached or the host is deinitialized.
    unmount: ?*const fn (state: *anyopaque, allocator: std.mem.Allocator) void = null,
    /// Optional layout measurement callback returning preferred `(width, height)`.
    measure: ?*const fn (
        state: *anyopaque,
        tree: *const ui_core.UiTree,
        node_id: ui_core.UiNodeId,
        avail_width: f32,
        avail_height: f32,
    ) MeasureResult = null,
    /// Optional layout arrangement callback invoked after a node's final rectangle is computed.
    arrange: ?*const fn (
        state: *anyopaque,
        tree: *ui_core.UiTree,
        node_id: ui_core.UiNodeId,
        rect: ui_core.Rect,
    ) void = null,
    /// Optional input event handler; returns `true` if the event was consumed.
    event: ?*const fn (
        state: *anyopaque,
        tree: *ui_core.UiTree,
        node_id: ui_core.UiNodeId,
        event_ptr: *const anyopaque,
    ) bool = null,
    /// Optional per-frame simulation update callback.
    update: ?*const fn (
        state: *anyopaque,
        tree: *ui_core.UiTree,
        node_id: ui_core.UiNodeId,
        dt: f32,
    ) void = null,
    /// Optional custom rendering callback appending `graphics.DrawCommand` items.
    paint: ?*const fn (
        state: *anyopaque,
        tree: *const ui_core.UiTree,
        node_id: ui_core.UiNodeId,
        rect: ui_core.Rect,
        out_cmds: *std.ArrayList(graphics.DrawCommand),
        allocator: std.mem.Allocator,
    ) anyerror!void = null,
};

/// Typed descriptor used to generate a `BehaviorVTable` for a concrete `State` type.
pub fn BehaviorDescriptor(comptime State: type) type {
    return struct {
        /// Optional cleanup callback invoked on detach/deinit.
        unmount: ?*const fn (state: *State, allocator: std.mem.Allocator) void = null,
        /// Optional measurement callback.
        measure: ?*const fn (
            state: *State,
            tree: *const ui_core.UiTree,
            node_id: ui_core.UiNodeId,
            avail_width: f32,
            avail_height: f32,
        ) MeasureResult = null,
        /// Optional arrangement callback.
        arrange: ?*const fn (
            state: *State,
            tree: *ui_core.UiTree,
            node_id: ui_core.UiNodeId,
            rect: ui_core.Rect,
        ) void = null,
        /// Optional event handler; returns `true` when consumed.
        event: ?*const fn (
            state: *State,
            tree: *ui_core.UiTree,
            node_id: ui_core.UiNodeId,
            event_ptr: *const anyopaque,
        ) bool = null,
        /// Optional per-frame update callback.
        update: ?*const fn (
            state: *State,
            tree: *ui_core.UiTree,
            node_id: ui_core.UiNodeId,
            dt: f32,
        ) void = null,
        /// Optional custom paint callback.
        paint: ?*const fn (
            state: *State,
            tree: *const ui_core.UiTree,
            node_id: ui_core.UiNodeId,
            rect: ui_core.Rect,
            out_cmds: *std.ArrayList(graphics.DrawCommand),
            allocator: std.mem.Allocator,
        ) anyerror!void = null,

        /// Generates a static `BehaviorVTable` wrapping the configured typed callbacks.
        pub fn vtable(comptime desc: @This()) BehaviorVTable {
            return .{
                .unmount = if (desc.unmount) |cb| struct {
                    fn call(raw: *anyopaque, allocator: std.mem.Allocator) void {
                        const s: *State = @ptrCast(@alignCast(raw));
                        cb(s, allocator);
                    }
                }.call else null,
                .measure = if (desc.measure) |cb| struct {
                    fn call(
                        raw: *anyopaque,
                        tree: *const ui_core.UiTree,
                        node_id: ui_core.UiNodeId,
                        avail_width: f32,
                        avail_height: f32,
                    ) MeasureResult {
                        const s: *State = @ptrCast(@alignCast(raw));
                        return cb(s, tree, node_id, avail_width, avail_height);
                    }
                }.call else null,
                .arrange = if (desc.arrange) |cb| struct {
                    fn call(
                        raw: *anyopaque,
                        tree: *ui_core.UiTree,
                        node_id: ui_core.UiNodeId,
                        rect: ui_core.Rect,
                    ) void {
                        const s: *State = @ptrCast(@alignCast(raw));
                        cb(s, tree, node_id, rect);
                    }
                }.call else null,
                .event = if (desc.event) |cb| struct {
                    fn call(
                        raw: *anyopaque,
                        tree: *ui_core.UiTree,
                        node_id: ui_core.UiNodeId,
                        event_ptr: *const anyopaque,
                    ) bool {
                        const s: *State = @ptrCast(@alignCast(raw));
                        return cb(s, tree, node_id, event_ptr);
                    }
                }.call else null,
                .update = if (desc.update) |cb| struct {
                    fn call(
                        raw: *anyopaque,
                        tree: *ui_core.UiTree,
                        node_id: ui_core.UiNodeId,
                        dt: f32,
                    ) void {
                        const s: *State = @ptrCast(@alignCast(raw));
                        cb(s, tree, node_id, dt);
                    }
                }.call else null,
                .paint = if (desc.paint) |cb| struct {
                    fn call(
                        raw: *anyopaque,
                        tree: *const ui_core.UiTree,
                        node_id: ui_core.UiNodeId,
                        rect: ui_core.Rect,
                        out_cmds: *std.ArrayList(graphics.DrawCommand),
                        allocator: std.mem.Allocator,
                    ) anyerror!void {
                        const s: *State = @ptrCast(@alignCast(raw));
                        return cb(s, tree, node_id, rect, out_cmds, allocator);
                    }
                }.call else null,
            };
        }
    };
}

fn typeId(comptime T: type) usize {
    const H = struct {
        var marker: u8 = 0;
        const _t = T;
    };
    _ = H._t;
    return @intFromPtr(&H.marker);
}

/// Hosts typed custom behaviors attached to `UiNodeId` instances.
pub const BehaviorHost = struct {
    const Entry = struct {
        node_id: ui_core.UiNodeId,
        state: *anyopaque,
        vtable: *const BehaviorVTable,
        type_id: usize,
        destroy_fn: *const fn (*anyopaque, std.mem.Allocator) void,
    };

    allocator: std.mem.Allocator,
    entries: std.AutoArrayHashMapUnmanaged(u64, Entry) = .{},

    /// Initializes an empty `BehaviorHost` using `allocator` for state storage.
    pub fn init(allocator: std.mem.Allocator) BehaviorHost {
        return .{ .allocator = allocator };
    }

    /// Detaches and unmounts all remaining behaviors, freeing all owned state.
    pub fn deinit(self: *BehaviorHost) void {
        for (self.entries.values()) |entry| {
            if (entry.vtable.unmount) |unmount_fn| {
                unmount_fn(entry.state, self.allocator);
            }
            entry.destroy_fn(entry.state, self.allocator);
        }
        self.entries.deinit(self.allocator);
    }

    /// Attaches a typed behavior to `node_id`, replacing any previously attached behavior.
    ///
    /// `init_args` may be either an initialized `State` value or a tuple of arguments
    /// forwarded to `State.init(...)` when `State` declares `pub fn init`.
    pub fn attach(
        self: *BehaviorHost,
        comptime State: type,
        node_id: ui_core.UiNodeId,
        comptime desc: BehaviorDescriptor(State),
        init_args: anytype,
    ) !*State {
        const key: u64 = @bitCast(node_id);
        _ = self.detach(node_id);

        const state_ptr = try self.allocator.create(State);
        errdefer self.allocator.destroy(state_ptr);

        if (@TypeOf(init_args) == State) {
            state_ptr.* = init_args;
        } else if (@hasDecl(State, "init")) {
            state_ptr.* = @call(.auto, State.init, init_args);
        } else {
            @compileError("init_args must be of type State or State must declare pub fn init");
        }

        const static_vt = comptime desc.vtable();
        const destroy = struct {
            fn call(raw: *anyopaque, allocator: std.mem.Allocator) void {
                const s: *State = @ptrCast(@alignCast(raw));
                allocator.destroy(s);
            }
        }.call;

        self.entries.put(self.allocator, key, .{
            .node_id = node_id,
            .state = state_ptr,
            .vtable = &static_vt,
            .type_id = typeId(State),
            .destroy_fn = destroy,
        }) catch |err| {
            if (static_vt.unmount) |unmount_fn| {
                unmount_fn(state_ptr, self.allocator);
            }
            return err;
        };
        return state_ptr;
    }

    /// Returns the typed state pointer for `node_id`, or `null` if not attached or type-mismatched.
    pub fn getState(self: *BehaviorHost, comptime State: type, node_id: ui_core.UiNodeId) ?*State {
        const key: u64 = @bitCast(node_id);
        const entry = self.entries.get(key) orelse return null;
        if (entry.type_id != typeId(State)) return null;
        return @ptrCast(@alignCast(entry.state));
    }

    /// Detaches the behavior for `node_id`, invoking `unmount` exactly once if present.
    /// Returns `true` if a behavior was attached and removed.
    pub fn detach(self: *BehaviorHost, node_id: ui_core.UiNodeId) bool {
        const key: u64 = @bitCast(node_id);
        const kv = self.entries.fetchSwapRemove(key) orelse return false;
        if (kv.value.vtable.unmount) |unmount_fn| {
            unmount_fn(kv.value.state, self.allocator);
        }
        kv.value.destroy_fn(kv.value.state, self.allocator);
        return true;
    }

    /// Invokes the `measure` callback for `node_id` if attached and implemented.
    pub fn measureNode(
        self: *const BehaviorHost,
        tree: *const ui_core.UiTree,
        node_id: ui_core.UiNodeId,
        avail_width: f32,
        avail_height: f32,
    ) ?MeasureResult {
        const key: u64 = @bitCast(node_id);
        const entry = self.entries.get(key) orelse return null;
        const cb = entry.vtable.measure orelse return null;
        return cb(entry.state, tree, node_id, avail_width, avail_height);
    }

    /// Invokes the `arrange` callback for `node_id` if attached and implemented.
    pub fn arrangeNode(
        self: *BehaviorHost,
        tree: *ui_core.UiTree,
        node_id: ui_core.UiNodeId,
        rect: ui_core.Rect,
    ) void {
        const key: u64 = @bitCast(node_id);
        const entry = self.entries.get(key) orelse return;
        const cb = entry.vtable.arrange orelse return;
        cb(entry.state, tree, node_id, rect);
    }

    /// Dispatches an event to `node_id`'s `event` callback, returning `true` if consumed.
    pub fn dispatchEvent(
        self: *BehaviorHost,
        tree: *ui_core.UiTree,
        node_id: ui_core.UiNodeId,
        event_ptr: *const anyopaque,
    ) bool {
        const key: u64 = @bitCast(node_id);
        const entry = self.entries.get(key) orelse return false;
        const cb = entry.vtable.event orelse return false;
        return cb(entry.state, tree, node_id, event_ptr);
    }

    /// Prunes behaviors whose `UiNodeId` is no longer alive in `tree`, then invokes
    /// `update` on all remaining attached behaviors that implement it.
    pub fn updateAll(self: *BehaviorHost, tree: *ui_core.UiTree, dt: f32) void {
        var i: usize = 0;
        while (i < self.entries.count()) {
            const entry = self.entries.values()[i];
            if (tree.resolveId(entry.node_id) == null) {
                const key: u64 = @bitCast(entry.node_id);
                if (self.entries.fetchSwapRemove(key)) |kv| {
                    if (kv.value.vtable.unmount) |unmount_fn| {
                        unmount_fn(kv.value.state, self.allocator);
                    }
                    kv.value.destroy_fn(kv.value.state, self.allocator);
                }
                continue;
            }
            i += 1;
        }
        for (self.entries.values()) |entry| {
            if (entry.vtable.update) |cb| {
                cb(entry.state, tree, entry.node_id, dt);
            }
        }
    }

    /// Invokes `paint` for `node_id` if attached and implemented.
    pub fn paintNode(
        self: *const BehaviorHost,
        tree: *const ui_core.UiTree,
        node_id: ui_core.UiNodeId,
        rect: ui_core.Rect,
        out_cmds: *std.ArrayList(graphics.DrawCommand),
        allocator: std.mem.Allocator,
    ) anyerror!void {
        const key: u64 = @bitCast(node_id);
        const entry = self.entries.get(key) orelse return;
        const cb = entry.vtable.paint orelse return;
        return cb(entry.state, tree, node_id, rect, out_cmds, allocator);
    }
};
