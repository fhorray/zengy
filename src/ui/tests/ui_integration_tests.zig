//! Integration and regression tests for UI runtime, event routing, bindings, drag-drop, focus, and router.

const std = @import("std");
const ui_core = @import("ui_core");

test "UiRuntime.destroySubtree and destroyNode atomically clean up all subsystems" {
    var rt = ui_core.runtime.UiRuntime.init(std.testing.allocator);
    defer rt.deinit();

    const UnmountTracker = struct {
        count: *usize,
        pub fn onUnmount(self: *@This(), _: std.mem.Allocator) void {
            self.count.* += 1;
        }
    };
    const BehaviorDesc = ui_core.behavior.BehaviorDescriptor(UnmountTracker){
        .unmount = UnmountTracker.onUnmount,
    };

    const NoopListener = struct {
        fn onEvent(_: ?*anyopaque, _: *ui_core.event_router.UiEvent) void {}
        fn onBind(_: ?*anyopaque, _: []const u8, _: ui_core.binding.BindingValue) void {}
    };

    const parent = try rt.tree.createNode(null, .{ .id = "parent", .kind = .panel });
    const child = try rt.tree.createNode(parent, .{ .id = "child", .kind = .button });
    const sibling = try rt.tree.createNode(null, .{ .id = "sibling", .kind = .button });

    const parent_id = rt.tree.idOf(parent).?;
    const child_id = rt.tree.idOf(child).?;
    const sibling_id = rt.tree.idOf(sibling).?;

    var unmounted: usize = 0;
    _ = try rt.behaviors.attach(UnmountTracker, parent_id, BehaviorDesc, UnmountTracker{ .count = &unmounted });
    _ = try rt.behaviors.attach(UnmountTracker, child_id, BehaviorDesc, UnmountTracker{ .count = &unmounted });
    _ = try rt.behaviors.attach(UnmountTracker, sibling_id, BehaviorDesc, UnmountTracker{ .count = &unmounted });

    try rt.events.on(parent_id, .click, true, NoopListener.onEvent, null);
    try rt.events.on(child_id, .click, false, NoopListener.onEvent, null);
    try rt.events.on(sibling_id, .click, false, NoopListener.onEvent, null);

    try rt.bindings.subscribe("hp", parent_id, NoopListener.onBind, null);
    try rt.bindings.subscribe("hp", child_id, NoopListener.onBind, null);
    try rt.bindings.subscribe("hp", sibling_id, NoopListener.onBind, null);

    try rt.transitions.start(.{ .node = parent_id, .duration_s = 1.0, .from_alpha = 0.0, .to_alpha = 1.0 });
    try rt.transitions.start(.{ .node = child_id, .duration_s = 1.0, .from_alpha = 0.0, .to_alpha = 1.0 });
    try rt.transitions.start(.{ .node = sibling_id, .duration_s = 1.0, .from_alpha = 0.0, .to_alpha = 1.0 });

    // Destroying parent subtree must clean up parent + child, leaving sibling intact.
    rt.destroySubtree(parent);

    try std.testing.expectEqual(@as(usize, 2), unmounted);
    try std.testing.expectEqual(@as(usize, 1), rt.behaviors.entries.count());
    try std.testing.expectEqual(@as(usize, 1), rt.events.listeners.items.len);
    try std.testing.expectEqual(@as(usize, 1), rt.bindings.subscriptions.items.len);
    try std.testing.expectEqual(@as(usize, 1), rt.transitions.items.items.len);
    try std.testing.expectEqual(@as(usize, 1), rt.tree.nodeCount());
    try std.testing.expect(rt.tree.resolveId(parent_id) == null);
    try std.testing.expect(rt.tree.resolveId(child_id) == null);
    try std.testing.expect(rt.tree.resolveId(sibling_id) != null);

    // destroyNode cleans up the remaining sibling node.
    rt.destroyNode(sibling);
    try std.testing.expectEqual(@as(usize, 3), unmounted);
    try std.testing.expectEqual(@as(usize, 0), rt.behaviors.entries.count());
    try std.testing.expectEqual(@as(usize, 0), rt.events.listeners.items.len);
    try std.testing.expectEqual(@as(usize, 0), rt.bindings.subscriptions.items.len);
    try std.testing.expectEqual(@as(usize, 0), rt.transitions.items.items.len);
    try std.testing.expectEqual(@as(usize, 0), rt.tree.nodeCount());
}

test "EventRouter.dispatch handles listener mutation during dispatch and stop_propagation" {
    var tree = ui_core.UiTree.init(std.testing.allocator);
    defer tree.deinit();

    const root = try tree.createNode(null, .{ .id = "root", .kind = .panel });
    const child = try tree.createNode(root, .{ .id = "child", .kind = .button });
    const root_id = tree.idOf(root).?;
    const child_id = tree.idOf(child).?;

    var router = ui_core.event_router.EventRouter.init(std.testing.allocator);
    defer router.deinit();

    const MutCtx = struct {
        router: *ui_core.event_router.EventRouter,
        target_id: ui_core.UiNodeId,
        first_calls: usize = 0,
        second_calls: usize = 0,
        root_bubble_calls: usize = 0,

        fn noop(_: ?*anyopaque, _: *ui_core.event_router.UiEvent) void {}

        fn firstListener(raw: ?*anyopaque, _: *ui_core.event_router.UiEvent) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.first_calls += 1;
            // Remove all listeners on target_id and append many new ones to trigger reallocation.
            self.router.offNode(self.target_id);
            for (0..32) |_| {
                self.router.on(self.target_id, .click, false, noop, null) catch {};
            }
        }

        fn secondListener(raw: ?*anyopaque, _: *ui_core.event_router.UiEvent) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.second_calls += 1;
        }

        fn rootBubbleListener(raw: ?*anyopaque, _: *ui_core.event_router.UiEvent) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.root_bubble_calls += 1;
        }

        fn stopInCapture(_: ?*anyopaque, ev: *ui_core.event_router.UiEvent) void {
            ev.stopPropagation();
        }
    };

    var ctx = MutCtx{ .router = &router, .target_id = child_id };
    try router.on(child_id, .click, false, MutCtx.firstListener, &ctx);
    try router.on(child_id, .click, false, MutCtx.secondListener, &ctx);
    try router.on(root_id, .click, false, MutCtx.rootBubbleListener, &ctx);

    var ev = ui_core.event_router.UiEvent{
        .kind = .click,
        .target = child_id,
        .current_target = child_id,
    };
    try router.dispatch(&tree, child, &ev);

    // Both target listeners registered before dispatch ran, and bubble to root ran.
    try std.testing.expectEqual(@as(usize, 1), ctx.first_calls);
    try std.testing.expectEqual(@as(usize, 1), ctx.second_calls);
    try std.testing.expectEqual(@as(usize, 1), ctx.root_bubble_calls);

    // Now test stop_propagation in capture phase stops target and bubble phases.
    try router.on(root_id, .click, true, MutCtx.stopInCapture, null);
    var ev2 = ui_core.event_router.UiEvent{
        .kind = .click,
        .target = child_id,
        .current_target = child_id,
    };
    try router.dispatch(&tree, child, &ev2);
    try std.testing.expect(ev2.stop_propagation);
    try std.testing.expectEqual(@as(usize, 1), ctx.root_bubble_calls);
}

test "BindingStore.setAndNotify guards against same-key and cross-key reentrant loops" {
    var store = ui_core.binding.BindingStore.init(std.testing.allocator);
    defer store.deinit();

    const SameKeyCtx = struct {
        store: *ui_core.binding.BindingStore,
        calls: usize = 0,
        fn onChanged(raw: ?*anyopaque, _: []const u8, val: ui_core.binding.BindingValue) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.calls += 1;
            // Attempt infinite same-key reentrant feedback.
            self.store.setAndNotify("hp", .{ .int_ = val.int_ + 1 }) catch {};
        }
    };

    var same_ctx = SameKeyCtx{ .store = &store };
    const n1: ui_core.UiNodeId = @bitCast(@as(u64, 10));
    try store.subscribe("hp", n1, SameKeyCtx.onChanged, &same_ctx);
    try store.setAndNotify("hp", .{ .int_ = 1 });
    try std.testing.expectEqual(@as(usize, 1), same_ctx.calls);
    try std.testing.expectEqual(@as(i64, 1), store.get("hp").?.int_);
    try std.testing.expectEqual(@as(u32, 0), store.notify_depth);

    // Cross-key ping-pong loop: a -> b -> a -> ... (also creates new keys to exercise rehashing)
    const CrossCtx = struct {
        store: *ui_core.binding.BindingStore,
        calls: usize = 0,
        fn onA(raw: ?*anyopaque, _: []const u8, val: ui_core.binding.BindingValue) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.calls += 1;
            var buf: [16]u8 = undefined;
            const temp_key = std.fmt.bufPrint(&buf, "tmp_{d}", .{self.calls}) catch "tmp";
            _ = self.store.set(temp_key, .{ .int_ = 1 }) catch {};
            self.store.setAndNotify("b", .{ .int_ = val.int_ + 1 }) catch {};
        }
        fn onB(raw: ?*anyopaque, _: []const u8, val: ui_core.binding.BindingValue) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.calls += 1;
            self.store.setAndNotify("a", .{ .int_ = val.int_ + 1 }) catch {};
        }
    };

    var cross_ctx = CrossCtx{ .store = &store };
    const n2: ui_core.UiNodeId = @bitCast(@as(u64, 20));
    try store.subscribe("a", n2, CrossCtx.onA, &cross_ctx);
    try store.subscribe("b", n2, CrossCtx.onB, &cross_ctx);

    try store.setAndNotify("a", .{ .int_ = 1 });
    // "a" is still marked updating when "b" tries to write back to "a", so the 2-key cycle stops at 2.
    try std.testing.expectEqual(@as(usize, 2), cross_ctx.calls);
    try std.testing.expectEqual(@as(u32, 0), store.notify_depth);

    // Distinct-key chain k_0 -> k_1 -> ... -> k_20 exercises max_notify_depth cap.
    const ChainCtx = struct {
        store: *ui_core.binding.BindingStore,
        calls: usize = 0,
        fn onChain(raw: ?*anyopaque, _: []const u8, val: ui_core.binding.BindingValue) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.calls += 1;
            var buf: [16]u8 = undefined;
            const next_key = std.fmt.bufPrint(&buf, "chain_{d}", .{val.int_ + 1}) catch return;
            self.store.setAndNotify(next_key, .{ .int_ = val.int_ + 1 }) catch {};
        }
    };
    var chain_ctx = ChainCtx{ .store = &store };
    const n3: ui_core.UiNodeId = @bitCast(@as(u64, 30));
    for (0..25) |i| {
        var buf: [16]u8 = undefined;
        const key_name = try std.fmt.bufPrint(&buf, "chain_{d}", .{i});
        try store.subscribe(key_name, n3, ChainCtx.onChain, &chain_ctx);
    }
    try store.setAndNotify("chain_0", .{ .int_ = 0 });
    try std.testing.expectEqual(@as(usize, ui_core.binding.BindingStore.max_notify_depth), chain_ctx.calls);
    try std.testing.expectEqual(@as(u32, 0), store.notify_depth);
}

test "DragDropState.cancelDrag resets all transient fields and handleKeyCancel/handleFocusLost work" {
    var dd = ui_core.drag_drop.DragDropState{};
    dd.drag_threshold_px = 6.0;
    const src: ui_core.UiNodeId = @bitCast(@as(u64, 1));
    const tgt: ui_core.UiNodeId = @bitCast(@as(u64, 2));

    dd.beginDrag(src, .{ .item_id = 42, .count = 3 }, 100.0, 200.0);
    dd.updateDrag(150.0, 250.0, tgt);
    try std.testing.expect(dd.active);
    try std.testing.expect(dd.threshold_met);

    // Non-escape key does not cancel.
    try std.testing.expect(!dd.handleKeyCancel(false));
    try std.testing.expect(dd.active);

    // Escape key cancels and resets all transient fields.
    try std.testing.expect(dd.handleKeyCancel(true));
    try std.testing.expect(!dd.active);
    try std.testing.expect(dd.source_node == null);
    try std.testing.expect(dd.hover_target == null);
    try std.testing.expectEqual(@as(u64, 0), dd.payload.item_id);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), dd.pointer_x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), dd.pointer_y, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), dd.start_x, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), dd.start_y, 1e-6);
    try std.testing.expect(!dd.threshold_met);
    try std.testing.expectApproxEqAbs(@as(f32, 6.0), dd.drag_threshold_px, 1e-6);

    // Focus loss cancels active drag and returns false when already inactive.
    dd.beginDrag(src, .{ .item_id = 7 }, 10.0, 20.0);
    try std.testing.expect(dd.handleFocusLost());
    try std.testing.expect(!dd.active);
    try std.testing.expect(!dd.handleFocusLost());
}

test "TooltipState.update does not panic when viewport is smaller than tooltip" {
    var tip = ui_core.focus.TooltipState{ .delay_s = 0.0 };
    const node: ui_core.UiNodeId = @bitCast(@as(u64, 1));
    tip.update(node, 0.1, 20.0, 20.0, 120.0, 60.0, 50.0, 30.0);
    try std.testing.expect(tip.visible);
    try std.testing.expectApproxEqAbs(@as(f32, 8.0), tip.x, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 8.0), tip.y, 1e-5);
}

test "UiRouter.pop sanitizes focus when no restore target exists" {
    var tree = ui_core.UiTree.init(std.testing.allocator);
    defer tree.deinit();

    const screen_a = try tree.createNode(null, .{ .id = "screen_a", .kind = .panel });
    const screen_b = try tree.createNode(null, .{ .id = "screen_b", .kind = .panel });
    const btn_b = try tree.createNode(screen_b, .{ .id = "btn_b", .kind = .button, .focusable = true });

    var router = ui_core.router.UiRouter.init(std.testing.allocator);
    defer router.deinit();

    try router.push(&tree, tree.idOf(screen_a).?);
    try router.push(&tree, tree.idOf(screen_b).?);
    tree.setFocus(btn_b, true);
    try std.testing.expectEqual(@as(?usize, btn_b), tree.focused_node);

    _ = router.pop(&tree);
    // screen_b is now hidden, so focus must not remain trapped on btn_b.
    try std.testing.expect(tree.focused_node == null);
}
