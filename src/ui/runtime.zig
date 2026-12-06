//! Unified UI runtime coordinating tree, events, behaviors, bindings, transitions, router, and toasts.

const std = @import("std");
const graphics = @import("graphics");
const ui_core = @import("ui_core.zig");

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
        };
    }

    /// Releases all resources owned by the UI runtime subsystems.
    pub fn deinit(self: *UiRuntime) void {
        self.toasts.deinit();
        self.router.deinit();
        self.transitions.deinit();
        self.bindings.deinit();
        self.behaviors.deinit();
        self.events.deinit();
        self.tree.deinit();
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
        self.behaviors.updateAll(&self.tree, game_dt);
        self.transitions.stepWithClocks(&self.tree, realtime_dt, game_dt);
        self.toasts.step(realtime_dt);
        self.tree.setViewport(viewport_w, viewport_h, dpi_scale);
        self.tree.layoutIfDirty(viewport_w, viewport_h);
    }

    /// Emits backend-neutral draw commands for the current UI tree into `out_cmds`.
    pub fn paint(
        self: *const UiRuntime,
        frame_allocator: std.mem.Allocator,
        out_cmds: *std.ArrayList(graphics.DrawCommand),
    ) !void {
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
        if (idx >= self.tree.nodes.items.len) return;
        if (!self.tree.nodes.items[idx].alive) return;
        self.cleanupSubtreeSubsystems(idx);
        self.tree.removeSubtree(idx);
    }

    fn cleanupSubtreeSubsystems(self: *UiRuntime, idx: usize) void {
        if (idx >= self.tree.nodes.items.len) return;
        const node = &self.tree.nodes.items[idx];
        if (!node.alive) return;

        for (node.children.items) |c_idx| {
            self.cleanupSubtreeSubsystems(c_idx);
        }

        if (self.tree.idOf(idx)) |id| {
            _ = self.behaviors.detach(id);
            self.events.offNode(id);
            self.bindings.unsubscribeNode(id);
            self.transitions.cancel(id);
        }
    }
};
