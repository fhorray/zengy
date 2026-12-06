//! Ordered UI event routing with capture, target, and bubble phases.

const std = @import("std");
const ui_core = @import("ui_core.zig");

/// Propagation phase of a `UiEvent` during dispatch.
pub const EventPhase = enum {
    /// Traveling from the root ancestor down toward the target's parent.
    capture,
    /// Executing on the target node itself.
    target,
    /// Traveling from the target's parent back up toward the root ancestor.
    bubble,
};

/// Semantic kinds of UI events routed through `EventRouter`.
pub const UiEventKind = enum {
    pointer_down,
    pointer_up,
    pointer_move,
    pointer_enter,
    pointer_leave,
    click,
    wheel,
    key_down,
    key_up,
    text_input,
    focus_gained,
    focus_lost,
    activate,
    cancel,
    custom,
};

/// Mutable event payload passed to registered `EventListenerFn` callbacks.
pub const UiEvent = struct {
    /// Semantic kind of this event.
    kind: UiEventKind,
    /// Current propagation phase.
    phase: EventPhase = .target,
    /// Generational ID of the original target node.
    target: ui_core.UiNodeId,
    /// Generational ID of the node whose listeners are currently executing.
    current_target: ui_core.UiNodeId,
    /// Pointer X coordinate in local node space, if applicable.
    local_x: f32 = 0,
    /// Pointer Y coordinate in local node space, if applicable.
    local_y: f32 = 0,
    /// When true, halts further propagation across remaining phases and nodes.
    stop_propagation: bool = false,
    /// When true, signals that default handling should be suppressed.
    default_prevented: bool = false,
    /// Application-defined tag for `.custom` events.
    custom_tag: u64 = 0,

    /// Stops further propagation of this event to subsequent nodes and phases.
    pub fn stopPropagation(self: *UiEvent) void {
        self.stop_propagation = true;
    }

    /// Marks this event as having its default action prevented.
    pub fn preventDefault(self: *UiEvent) void {
        self.default_prevented = true;
    }
};

/// Callback signature for UI event listeners.
pub const EventListenerFn = *const fn (ctx: ?*anyopaque, event: *UiEvent) void;

/// Stored listener registration entry.
const ListenerEntry = struct {
    node_id: ui_core.UiNodeId,
    kind: UiEventKind,
    capture: bool,
    listener: EventListenerFn,
    ctx: ?*anyopaque,
};

/// Dispatches `UiEvent` instances through a `UiTree` in capture -> target -> bubble order.
pub const EventRouter = struct {
    allocator: std.mem.Allocator,
    listeners: std.ArrayList(ListenerEntry) = .empty,

    /// Initializes an empty `EventRouter`.
    pub fn init(allocator: std.mem.Allocator) EventRouter {
        return .{ .allocator = allocator };
    }

    /// Releases all listener storage owned by this router.
    pub fn deinit(self: *EventRouter) void {
        self.listeners.deinit(self.allocator);
    }

    /// Registers a listener for `(node_id, kind)` in either capture (`capture = true`) or target/bubble (`capture = false`) phase.
    pub fn on(
        self: *EventRouter,
        node_id: ui_core.UiNodeId,
        kind: UiEventKind,
        capture: bool,
        listener: EventListenerFn,
        ctx: ?*anyopaque,
    ) !void {
        try self.listeners.append(self.allocator, .{
            .node_id = node_id,
            .kind = kind,
            .capture = capture,
            .listener = listener,
            .ctx = ctx,
        });
    }

    /// Removes all listeners registered for `node_id`.
    pub fn offNode(self: *EventRouter, node_id: ui_core.UiNodeId) void {
        var i: usize = 0;
        while (i < self.listeners.items.len) {
            if (self.listeners.items[i].node_id == node_id) {
                _ = self.listeners.orderedRemove(i);
            } else {
                i += 1;
            }
        }
    }

    /// Dispatches `event` to `target_idx` in `tree` following capture (root -> parent) -> target -> bubble (parent -> root) order.
    pub fn dispatch(
        self: *const EventRouter,
        tree: *const ui_core.UiTree,
        target_idx: usize,
        event: *UiEvent,
    ) !void {
        if (event.stop_propagation) return;
        if (target_idx >= tree.nodes.items.len) return;
        const target_node = tree.nodes.items[target_idx];
        if (!target_node.alive) return;

        var ancestors: std.ArrayList(usize) = .empty;
        defer ancestors.deinit(self.allocator);

        var cur_parent = target_node.parent;
        while (cur_parent) |p_idx| {
            if (p_idx >= tree.nodes.items.len) break;
            const p_node = tree.nodes.items[p_idx];
            if (!p_node.alive) break;
            try ancestors.append(self.allocator, p_idx);
            cur_parent = p_node.parent;
        }

        var snapshot: std.ArrayList(ListenerEntry) = .empty;
        defer snapshot.deinit(self.allocator);

        // 1. Capture phase: root -> parent
        var i: usize = ancestors.items.len;
        while (i > 0) {
            i -= 1;
            const anc_idx = ancestors.items[i];
            const anc_id = tree.idOf(anc_idx) orelse continue;
            event.phase = .capture;
            event.current_target = anc_id;
            try self.invokeListeners(&snapshot, anc_id, event, true);
            if (event.stop_propagation) return;
        }

        // 2. Target phase
        const target_id = tree.idOf(target_idx) orelse return;
        event.phase = .target;
        event.current_target = target_id;
        try self.invokeListeners(&snapshot, target_id, event, null);
        if (event.stop_propagation) return;

        // 3. Bubble phase: parent -> root
        for (ancestors.items) |anc_idx| {
            const anc_id = tree.idOf(anc_idx) orelse continue;
            event.phase = .bubble;
            event.current_target = anc_id;
            try self.invokeListeners(&snapshot, anc_id, event, false);
            if (event.stop_propagation) return;
        }
    }

    fn invokeListeners(
        self: *const EventRouter,
        snapshot: *std.ArrayList(ListenerEntry),
        node_id: ui_core.UiNodeId,
        event: *UiEvent,
        capture_filter: ?bool,
    ) !void {
        snapshot.clearRetainingCapacity();
        for (self.listeners.items) |entry| {
            if (entry.node_id == node_id and entry.kind == event.kind) {
                if (capture_filter) |cf| {
                    if (entry.capture != cf) continue;
                }
                try snapshot.append(self.allocator, entry);
            }
        }
        for (snapshot.items) |entry| {
            entry.listener(entry.ctx, event);
            if (event.stop_propagation) return;
        }
    }
};
