//! Unified UI runtime coordinating tree, events, behaviors, bindings, transitions, router, and toasts.

const std = @import("std");
const graphics = @import("graphics");
const ui_core = @import("ui_core.zig");

/// Backend-neutral draw command list emitted by `UiRuntime.paint`.
pub const DrawCmdList = std.ArrayList(graphics.DrawCommand);

/// Unified runtime owning all core UI subsystems and stepping them in deterministic order.
pub const UiRuntime = struct {
    /// Retained UI node tree.
    tree: ui_core.UiTree,
    /// Capture/target/bubble event router.
    events: ui_core.event_router.EventRouter,
    /// Custom component and behavior host.
    behaviors: ui_core.behavior.BehaviorHost,
    /// Change-driven typed data binding store.
    bindings: ui_core.binding.BindingStore,
    /// Eased UI property transition manager.
    transitions: ui_core.transitions.TransitionManager,
    /// Stack-based screen router.
    router: ui_core.router.UiRouter,
    /// Auto-expiring notification toast queue.
    toasts: ui_core.router.ToastQueue,
    /// Active drag-and-drop transaction state.
    drag_drop: ui_core.drag_drop.DragDropState = .{},

    /// Backend-neutral input snapshot consumed by `UiRuntime.stepWithInput`.
    pub const UiInputSnapshot = struct {
        mouse_x: f32 = 0,
        mouse_y: f32 = 0,
        left_down: bool = false,
        left_clicked: bool = false,
        left_released: bool = false,
        right_down: bool = false,
        right_clicked: bool = false,
        right_released: bool = false,
        middle_down: bool = false,
        middle_clicked: bool = false,
        middle_released: bool = false,
        wheel_dx: f32 = 0,
        wheel_dy: f32 = 0,
        key_down_code: u16 = 0,
        key_up_code: u16 = 0,
        tab_pressed: bool = false,
        escape_pressed: bool = false,
        shift: bool = false,
        ctrl: bool = false,
        alt: bool = false,
        /// Bitmask of active modifiers (bit 0 = shift, bit 1 = ctrl, bit 2 = alt).
        modifiers: u8 = 0,
        text: []const u8 = "",
        timestamp_s: f64 = 0,
    };

    /// Callback invoked after `EventRouter` and `BehaviorHost` when `ev.default_prevented` is false.
    pub const WidgetDispatchFn = *const fn (
        ctx: ?*anyopaque,
        tree: *ui_core.UiTree,
        target_idx: usize,
        ev: *ui_core.event_router.UiEvent,
        user_data: ?*anyopaque,
    ) bool;

    /// Initializes all UI subsystems using `allocator`.
    pub fn init(allocator: std.mem.Allocator) UiRuntime {
        return .{
            .tree = ui_core.UiTree.init(allocator),
            .events = ui_core.event_router.EventRouter.init(allocator),
            .behaviors = ui_core.behavior.BehaviorHost.init(allocator),
            .bindings = ui_core.binding.BindingStore.init(allocator),
            .transitions = ui_core.transitions.TransitionManager.init(allocator),
            .router = ui_core.router.UiRouter.init(allocator),
            .toasts = ui_core.router.ToastQueue.init(allocator),
            .drag_drop = .{},
        };
    }

    /// Releases all resources owned by the UI runtime subsystems.
    pub fn deinit(self: *UiRuntime) void {
        self.tree.hook_ctx = null;
        self.tree.measure_hook = null;
        self.tree.arrange_hook = null;
        self.tree.paint_hook = null;
        self.tree.destroy_hook = null;
        self.toasts.deinit();
        self.router.deinit();
        self.transitions.deinit();
        self.bindings.deinit();
        self.behaviors.deinit();
        self.events.deinit();
        self.tree.deinit();
    }

    /// Binds `UiTree` lifecycle, layout, and paint hooks to this `UiRuntime` instance.
    ///
    /// Safe to call repeatedly; only updates hooks when `self.tree.hook_ctx` does not
    /// already point to `self` (for example after returning `UiRuntime` by value from `init`).
    pub fn bindTreeHooks(self: *UiRuntime) void {
        if (self.tree.hook_ctx != @as(?*anyopaque, self)) {
            self.tree.hook_ctx = self;
            self.tree.measure_hook = onMeasureHook;
            self.tree.arrange_hook = onArrangeHook;
            self.tree.paint_hook = onPaintHook;
            self.tree.destroy_hook = onDestroyHook;
        }
    }

    fn onMeasureHook(
        ctx: ?*anyopaque,
        tree: *const ui_core.UiTree,
        node_id: ui_core.UiNodeId,
        avail_w: f32,
        avail_h: f32,
    ) ?ui_core.behavior.MeasureResult {
        const self: *UiRuntime = @ptrCast(@alignCast(ctx orelse return null));
        return self.behaviors.measureNode(tree, node_id, avail_w, avail_h);
    }

    fn onArrangeHook(
        ctx: ?*anyopaque,
        tree: *ui_core.UiTree,
        node_id: ui_core.UiNodeId,
        rect: ui_core.UiRect,
    ) void {
        const self: *UiRuntime = @ptrCast(@alignCast(ctx orelse return));
        self.behaviors.arrangeNode(tree, node_id, rect);
    }

    fn onPaintHook(
        ctx: ?*anyopaque,
        allocator: std.mem.Allocator,
        tree: *const ui_core.UiTree,
        node_id: ui_core.UiNodeId,
        rect: ui_core.UiRect,
        out_cmds: *std.ArrayList(graphics.DrawCommand),
    ) anyerror!bool {
        const self: *UiRuntime = @ptrCast(@alignCast(ctx orelse return false));
        try self.behaviors.paintNode(tree, node_id, rect, out_cmds, allocator);
        return false;
    }

    fn onDestroyHook(ctx: ?*anyopaque, node_id: ui_core.UiNodeId) void {
        const self: *UiRuntime = @ptrCast(@alignCast(ctx orelse return));
        _ = self.behaviors.detach(node_id);
        self.events.offNode(node_id);
        self.bindings.unsubscribeNode(node_id);
        self.transitions.cancel(node_id);
        if (self.drag_drop.active) {
            if (self.drag_drop.source_node) |src| {
                if (src == node_id) self.drag_drop.cancelDrag();
            }
            if (self.drag_drop.hover_target) |tgt| {
                if (tgt == node_id) self.drag_drop.hover_target = null;
            }
        }
    }

    fn dispatchToNode(
        self: *UiRuntime,
        target_idx: usize,
        ev: *ui_core.event_router.UiEvent,
        widgets: ?*anyopaque,
        widget_dispatch_fn: ?WidgetDispatchFn,
        widget_user_data: ?*anyopaque,
    ) !void {
        const target_id = self.tree.idOf(target_idx) orelse return;
        const init_pt = self.tree.screenToUi(ev.pointer_x, ev.pointer_y);
        const init_rect = self.tree.nodes.items[target_idx].layout;
        ev.phase = .target;
        ev.target = target_id;
        ev.current_target = target_id;
        ev.local_x = init_pt.x - init_rect.x;
        ev.local_y = init_pt.y - init_rect.y;

        try self.events.dispatch(&self.tree, target_idx, ev);

        // Re-resolve in case a listener destroyed or moved the target node, and restore target-phase metadata.
        const resolved_idx = self.tree.resolveId(target_id) orelse return;
        const rect = self.tree.nodes.items[resolved_idx].layout;
        const ui_pt = self.tree.screenToUi(ev.pointer_x, ev.pointer_y);
        ev.phase = .target;
        ev.current_target = target_id;
        ev.local_x = ui_pt.x - rect.x;
        ev.local_y = ui_pt.y - rect.y;

        if (self.behaviors.dispatchEvent(&self.tree, target_id, ev)) {
            ev.preventDefault();
        }
        if (!ev.default_prevented) {
            if (widget_dispatch_fn) |wfn| {
                const w_idx = self.tree.resolveId(target_id) orelse return;
                _ = wfn(widgets, &self.tree, w_idx, ev, widget_user_data);
            }
        }
    }

    /// Processes an optional `UiInputSnapshot` through `EventRouter`, `BehaviorHost`, and an
    /// optional default widget dispatcher (skipped when `ev.preventDefault()` is called),
    /// then steps runtime subsystems and layout. Returns `true` if UI consumed input.
    pub fn stepWithInput(
        self: *UiRuntime,
        input: ?UiInputSnapshot,
        widgets: ?*anyopaque,
        widget_dispatch_fn: ?WidgetDispatchFn,
        widget_user_data: ?*anyopaque,
        dt_s: f32,
        viewport_w: f32,
        viewport_h: f32,
        dpi_scale: f32,
    ) !bool {
        self.bindTreeHooks();

        const inp = input orelse {
            self.step(dt_s, dt_s, viewport_w, viewport_h, dpi_scale);
            return ui_core.focus.inputConsumed(&self.tree);
        };

        self.tree.frame_dt_s = dt_s;

        const prev_hovered_id = if (self.tree.hovered_node) |idx| self.tree.idOf(idx) else null;
        const hit_opt = self.tree.hitTest(inp.mouse_x, inp.mouse_y);
        const hit_id = if (hit_opt) |idx| self.tree.idOf(idx) else null;
        const ptr_target_opt = self.tree.pointer_capture_node orelse hit_opt;
        const ptr_target_id = if (ptr_target_opt) |idx| self.tree.idOf(idx) else null;

        _ = self.tree.updatePointer(inp.mouse_x, inp.mouse_y, inp.left_down, inp.left_clicked, inp.left_released);
        const new_hovered_id = if (self.tree.hovered_node) |idx| self.tree.idOf(idx) else null;

        if (prev_hovered_id != new_hovered_id) {
            if (prev_hovered_id) |leave_id| {
                if (self.tree.resolveId(leave_id)) |leave_idx| {
                    var leave_ev = ui_core.event_router.UiEvent{
                        .kind = .pointer_leave,
                        .target = .{ .index = 0, .generation = 0 },
                        .current_target = .{ .index = 0, .generation = 0 },
                        .pointer_x = inp.mouse_x,
                        .pointer_y = inp.mouse_y,
                        .modifiers = inp.modifiers,
                        .timestamp_s = inp.timestamp_s,
                    };
                    try self.dispatchToNode(leave_idx, &leave_ev, widgets, widget_dispatch_fn, widget_user_data);
                }
            }
            if (new_hovered_id) |enter_id| {
                if (self.tree.resolveId(enter_id)) |enter_idx| {
                    var enter_ev = ui_core.event_router.UiEvent{
                        .kind = .pointer_enter,
                        .target = .{ .index = 0, .generation = 0 },
                        .current_target = .{ .index = 0, .generation = 0 },
                        .pointer_x = inp.mouse_x,
                        .pointer_y = inp.mouse_y,
                        .modifiers = inp.modifiers,
                        .timestamp_s = inp.timestamp_s,
                    };
                    try self.dispatchToNode(enter_idx, &enter_ev, widgets, widget_dispatch_fn, widget_user_data);
                }
            }
        }

        if (ptr_target_id) |tid| {
            if (self.tree.resolveId(tid)) |t_idx| {
                var move_ev = ui_core.event_router.UiEvent{
                    .kind = .pointer_move,
                    .target = .{ .index = 0, .generation = 0 },
                    .current_target = .{ .index = 0, .generation = 0 },
                    .pointer_x = inp.mouse_x,
                    .pointer_y = inp.mouse_y,
                    .modifiers = inp.modifiers,
                    .timestamp_s = inp.timestamp_s,
                };
                try self.dispatchToNode(t_idx, &move_ev, widgets, widget_dispatch_fn, widget_user_data);

                if (inp.left_clicked) {
                    if (self.tree.resolveId(tid)) |cur_idx| {
                        var ev = ui_core.event_router.UiEvent{
                            .kind = .pointer_down,
                            .target = .{ .index = 0, .generation = 0 },
                            .current_target = .{ .index = 0, .generation = 0 },
                            .pointer_x = inp.mouse_x,
                            .pointer_y = inp.mouse_y,
                            .button = 0,
                            .modifiers = inp.modifiers,
                            .timestamp_s = inp.timestamp_s,
                        };
                        try self.dispatchToNode(cur_idx, &ev, widgets, widget_dispatch_fn, widget_user_data);
                    }
                }
                if (inp.left_released) {
                    if (self.tree.resolveId(tid)) |cur_idx| {
                        var ev = ui_core.event_router.UiEvent{
                            .kind = .pointer_up,
                            .target = .{ .index = 0, .generation = 0 },
                            .current_target = .{ .index = 0, .generation = 0 },
                            .pointer_x = inp.mouse_x,
                            .pointer_y = inp.mouse_y,
                            .button = 0,
                            .modifiers = inp.modifiers,
                            .timestamp_s = inp.timestamp_s,
                        };
                        try self.dispatchToNode(cur_idx, &ev, widgets, widget_dispatch_fn, widget_user_data);

                        if (hit_id != null and hit_id.? == tid) {
                            if (self.tree.resolveId(tid)) |click_idx| {
                                var click_ev = ui_core.event_router.UiEvent{
                                    .kind = .click,
                                    .target = .{ .index = 0, .generation = 0 },
                                    .current_target = .{ .index = 0, .generation = 0 },
                                    .pointer_x = inp.mouse_x,
                                    .pointer_y = inp.mouse_y,
                                    .button = 0,
                                    .modifiers = inp.modifiers,
                                    .timestamp_s = inp.timestamp_s,
                                };
                                try self.dispatchToNode(click_idx, &click_ev, widgets, widget_dispatch_fn, widget_user_data);
                            }
                        }
                    }
                }
                if (inp.right_clicked) {
                    if (self.tree.resolveId(tid)) |cur_idx| {
                        var ev = ui_core.event_router.UiEvent{
                            .kind = .pointer_down,
                            .target = .{ .index = 0, .generation = 0 },
                            .current_target = .{ .index = 0, .generation = 0 },
                            .pointer_x = inp.mouse_x,
                            .pointer_y = inp.mouse_y,
                            .button = 1,
                            .modifiers = inp.modifiers,
                            .timestamp_s = inp.timestamp_s,
                        };
                        try self.dispatchToNode(cur_idx, &ev, widgets, widget_dispatch_fn, widget_user_data);
                    }
                }
                if (inp.right_released) {
                    if (self.tree.resolveId(tid)) |cur_idx| {
                        var ev = ui_core.event_router.UiEvent{
                            .kind = .pointer_up,
                            .target = .{ .index = 0, .generation = 0 },
                            .current_target = .{ .index = 0, .generation = 0 },
                            .pointer_x = inp.mouse_x,
                            .pointer_y = inp.mouse_y,
                            .button = 1,
                            .modifiers = inp.modifiers,
                            .timestamp_s = inp.timestamp_s,
                        };
                        try self.dispatchToNode(cur_idx, &ev, widgets, widget_dispatch_fn, widget_user_data);
                    }
                }
                if (inp.middle_clicked) {
                    if (self.tree.resolveId(tid)) |cur_idx| {
                        var ev = ui_core.event_router.UiEvent{
                            .kind = .pointer_down,
                            .target = .{ .index = 0, .generation = 0 },
                            .current_target = .{ .index = 0, .generation = 0 },
                            .pointer_x = inp.mouse_x,
                            .pointer_y = inp.mouse_y,
                            .button = 2,
                            .modifiers = inp.modifiers,
                            .timestamp_s = inp.timestamp_s,
                        };
                        try self.dispatchToNode(cur_idx, &ev, widgets, widget_dispatch_fn, widget_user_data);
                    }
                }
                if (inp.middle_released) {
                    if (self.tree.resolveId(tid)) |cur_idx| {
                        var ev = ui_core.event_router.UiEvent{
                            .kind = .pointer_up,
                            .target = .{ .index = 0, .generation = 0 },
                            .current_target = .{ .index = 0, .generation = 0 },
                            .pointer_x = inp.mouse_x,
                            .pointer_y = inp.mouse_y,
                            .button = 2,
                            .modifiers = inp.modifiers,
                            .timestamp_s = inp.timestamp_s,
                        };
                        try self.dispatchToNode(cur_idx, &ev, widgets, widget_dispatch_fn, widget_user_data);
                    }
                }
            }
        }

        if (@abs(inp.wheel_dy) > 0.001 or @abs(inp.wheel_dx) > 0.001) {
            if (hit_id orelse ptr_target_id) |wid| {
                if (self.tree.resolveId(wid)) |w_idx| {
                var wheel_ev = ui_core.event_router.UiEvent{
                    .kind = .wheel,
                    .target = .{ .index = 0, .generation = 0 },
                    .current_target = .{ .index = 0, .generation = 0 },
                    .pointer_x = inp.mouse_x,
                    .pointer_y = inp.mouse_y,
                    .wheel_dx = inp.wheel_dx,
                    .wheel_dy = inp.wheel_dy,
                    .modifiers = inp.modifiers,
                    .timestamp_s = inp.timestamp_s,
                };
                try self.dispatchToNode(w_idx, &wheel_ev, widgets, widget_dispatch_fn, widget_user_data);
                if (!wheel_ev.default_prevented and @abs(inp.wheel_dy) > 0.001) {
                    _ = self.tree.handleScroll(inp.mouse_x, inp.mouse_y, inp.wheel_dy);
                }
                }
            }
        }

        var key_target_opt = self.tree.focused_node;
        if (inp.tab_pressed) {
            var tab_prevented = false;
            if (key_target_opt) |k_idx| {
                var tab_ev = ui_core.event_router.UiEvent{
                    .kind = .key_down,
                    .target = .{ .index = 0, .generation = 0 },
                    .current_target = .{ .index = 0, .generation = 0 },
                    .key_code = '\t',
                    .modifiers = inp.modifiers,
                    .timestamp_s = inp.timestamp_s,
                };
                try self.dispatchToNode(k_idx, &tab_ev, widgets, widget_dispatch_fn, widget_user_data);
                tab_prevented = tab_ev.default_prevented;
            }
            if (!tab_prevented) {
                _ = self.tree.focusNext(inp.shift);
            }
            key_target_opt = self.tree.focused_node;
        }

        if (inp.escape_pressed) {
            if (key_target_opt) |k_idx| {
                var esc_ev = ui_core.event_router.UiEvent{
                    .kind = .cancel,
                    .target = .{ .index = 0, .generation = 0 },
                    .current_target = .{ .index = 0, .generation = 0 },
                    .key_code = 27,
                    .modifiers = inp.modifiers,
                    .timestamp_s = inp.timestamp_s,
                };
                try self.dispatchToNode(k_idx, &esc_ev, widgets, widget_dispatch_fn, widget_user_data);
            }
        }

        if (inp.key_down_code != 0) {
            if (key_target_opt) |k_idx| {
                var kd_ev = ui_core.event_router.UiEvent{
                    .kind = .key_down,
                    .target = .{ .index = 0, .generation = 0 },
                    .current_target = .{ .index = 0, .generation = 0 },
                    .key_code = inp.key_down_code,
                    .modifiers = inp.modifiers,
                    .timestamp_s = inp.timestamp_s,
                };
                try self.dispatchToNode(k_idx, &kd_ev, widgets, widget_dispatch_fn, widget_user_data);
            }
        }

        if (inp.key_up_code != 0) {
            if (key_target_opt) |k_idx| {
                var ku_ev = ui_core.event_router.UiEvent{
                    .kind = .key_up,
                    .target = .{ .index = 0, .generation = 0 },
                    .current_target = .{ .index = 0, .generation = 0 },
                    .key_code = inp.key_up_code,
                    .modifiers = inp.modifiers,
                    .timestamp_s = inp.timestamp_s,
                };
                try self.dispatchToNode(k_idx, &ku_ev, widgets, widget_dispatch_fn, widget_user_data);
            }
        }

        if (inp.text.len > 0) {
            if (key_target_opt) |k_idx| {
                var txt_ev = ui_core.event_router.UiEvent{
                    .kind = .text_input,
                    .target = .{ .index = 0, .generation = 0 },
                    .current_target = .{ .index = 0, .generation = 0 },
                    .text = inp.text,
                    .modifiers = inp.modifiers,
                    .timestamp_s = inp.timestamp_s,
                };
                try self.dispatchToNode(k_idx, &txt_ev, widgets, widget_dispatch_fn, widget_user_data);
            }
        }

        self.step(dt_s, dt_s, viewport_w, viewport_h, dpi_scale);
        return ui_core.focus.inputConsumed(&self.tree) or (hit_opt != null);
    }

    /// Advances behaviors, transitions, and toasts, then updates viewport and layout if dirty.
    pub fn step(
        self: *UiRuntime,
        realtime_dt: f32,
        game_dt: f32,
        viewport_w: f32,
        viewport_h: f32,
        dpi_scale: f32,
    ) void {
        self.bindTreeHooks();
        self.behaviors.updateAll(&self.tree, game_dt);
        self.drag_drop.validateAlive(&self.tree);
        self.transitions.stepWithClocks(&self.tree, realtime_dt, game_dt);
        self.toasts.step(realtime_dt);
        self.tree.setViewport(viewport_w, viewport_h, dpi_scale);
        self.tree.layoutIfDirty(viewport_w, viewport_h);
    }

    /// Emits backend-neutral draw commands for the current UI tree into `out_cmds`.
    pub fn paint(
        self: *UiRuntime,
        frame_allocator: std.mem.Allocator,
        out_cmds: *std.ArrayList(graphics.DrawCommand),
    ) !void {
        self.bindTreeHooks();
        try self.tree.paint(frame_allocator, out_cmds);
    }

    /// Destroys a single node (and any descendants) while atomically cleaning up
    /// attached behaviors, event listeners, binding subscriptions, and transitions.
    pub fn destroyNode(self: *UiRuntime, idx: usize) void {
        self.destroySubtree(idx);
    }

    /// Destroys the subtree rooted at `idx` and cleans up all runtime subsystem state
    /// (behaviors, event listeners, binding subscriptions, and transitions) for every
    /// node in the subtree before removing it from `tree`.
    pub fn destroySubtree(self: *UiRuntime, idx: usize) void {
        self.bindTreeHooks();
        if (idx >= self.tree.nodes.items.len) return;
        if (!self.tree.nodes.items[idx].alive) return;
        self.tree.removeSubtree(idx);
    }
};
