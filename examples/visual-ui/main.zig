//! Visual UI Framework Showcase (`examples/visual-ui/main.zig`).
//!
//! Demonstrates Zengy's retained UI capabilities in a live native window:
//!   - Anchored HUD bar (`Anchor.top_left`), Lucide-style vector `IconKind`, gradient
//!     progress bar (`gradient_rect`), high-DPI viewport scaling & `DirtyFlags`
//!   - `ui_markup` HTML-like parser parity + interactive `textbox` with UTF-8 input
//!   - 40-slot Inventory (`LayoutMode.grid`, 8x5) + Container drop slots with `DragDropState`
//!   - Live pointer hover highlighting (`hover_bg_color`, `hover_border_color`) & centered text
//!   - Hover `TooltipState` with configurable delay and viewport clamping
//!   - Virtualized list (`VirtualGridWindow` over 10,000 items, bounded visible rows)
//!   - Directional arrow-key / gamepad focus traversal (`navigateDirectional`)
//!   - Text panel with UTF-8 `wrapText` and `LocalizationTable` preset toggle
//!   - Pause/Settings modal (`UiLayer.modal`) with dimmed fullscreen backdrop scrim,
//!     `FocusStack` restore, `inputConsumed`, `TransitionManager` alpha fade,
//!     `color_wheel` preview, and `reduced_motion` toggle
//!
//! Controls:
//!   Left Click & Drag : Drag items between Inventory and Container slots
//!   Mouse Wheel       : Scroll virtualized 10,000-item catalog
//!   Arrow Keys        : Directional focus navigation
//!   L                 : Toggle localization preset (when textbox/modal not capturing)
//!   Esc               : Open / Close Pause & Settings modal
//!
//! Run with: `zig build run-visual-ui -Dzengy-profile=desktop`

const std = @import("std");
const engine = @import("engine");
const zengy = @import("zengy");
const window = @import("window");
const window_sdl3 = @import("window_sdl3");
const graphics = @import("graphics");
const ui_core = @import("ui_core");
const ui_markup = @import("ui_markup");

const INVENTORY_SLOTS = 40;
const CONTAINER_SLOTS = 4;
const CATALOG_VISIBLE_ROWS = 7;
const CATALOG_TOTAL_ITEMS = 10_000;
const STAMINA_TRACK_INNER_W: f32 = 124.0;

// Shared modern dark-slate palette tokens.
const c_canvas = graphics.Color{ .r = 0.045, .g = 0.06, .b = 0.095, .a = 1.0 };
const c_surface = graphics.Color{ .r = 0.085, .g = 0.105, .b = 0.155, .a = 1.0 };
const c_surface_inset = graphics.Color{ .r = 0.055, .g = 0.072, .b = 0.11, .a = 1.0 };
const c_surface_border = graphics.Color{ .r = 0.18, .g = 0.22, .b = 0.30, .a = 0.85 };
const c_text_primary = graphics.Color{ .r = 0.93, .g = 0.95, .b = 0.99, .a = 1.0 };
const c_text_muted = graphics.Color{ .r = 0.68, .g = 0.75, .b = 0.86, .a = 1.0 };
const c_accent_cyan = graphics.Color{ .r = 0.42, .g = 0.76, .b = 0.98, .a = 1.0 };
const c_clear = graphics.Color{ .r = 0, .g = 0, .b = 0, .a = 0 };

const UiShowcaseState = struct {
    allocator: std.mem.Allocator,
    app: *engine.App,
    gfx: *graphics.GraphicsDeviceService,
    input: *window.InputService,
    tree: *ui_core.UiTree,
    rt: graphics.RenderTargetHandle,
    cmds: std.ArrayList(graphics.DrawCommand),
    focus_stack: ui_core.focus.FocusStack = .{},
    drag_drop: ui_core.drag_drop.DragDropState = .{},
    tooltip: ui_core.focus.TooltipState = .{ .delay_s = 0.25 },
    loc: ui_core.localization.LocalizationTable,
    bindings: ui_core.binding.BindingStore,
    transitions: ui_core.transitions.TransitionManager,

    inventory_items: [INVENTORY_SLOTS]u64 = @splat(0),
    container_items: [CONTAINER_SLOTS]u64 = @splat(0),
    slot_nodes: [INVENTORY_SLOTS]usize = undefined,
    container_nodes: [CONTAINER_SLOTS]usize = undefined,
    catalog_row_nodes: [CATALOG_VISIBLE_ROWS]usize = undefined,
    catalog_scroll_y: f32 = 0.0,
    credits: i64 = 1250,
    stamina: i64 = 92,
    wheel_hue: f32 = 210.0,
    compact_locale: bool = false,
    modal_open: bool = false,
    message_page: usize = 0,

    hud_status_idx: usize = 0,
    stamina_label_idx: usize = 0,
    stamina_fill_idx: usize = 0,
    hud_lang_btn_idx: usize = 0,
    message_text_idx: usize = 0,
    tooltip_idx: usize = 0,
    drag_badge_idx: usize = 0,
    modal_backdrop_idx: usize = 0,
    modal_root_idx: usize = 0,
    modal_resume_idx: usize = 0,
    modal_motion_idx: usize = 0,
    modal_wheel_idx: usize = 0,
    catalog_title_idx: usize = 0,

    fn itemName(self: *const UiShowcaseState, id: u64) []const u8 {
        return switch (id) {
            1 => if (self.compact_locale) "MED" else "Medkit",
            2 => if (self.compact_locale) "LGT" else "Torch",
            3 => if (self.compact_locale) "PWR" else "Cell",
            4 => if (self.compact_locale) "KEY" else "Keycard",
            else => "--",
        };
    }

    fn itemFullTitle(id: u64) []const u8 {
        return switch (id) {
            1 => "Field Medkit (+25 HP)",
            2 => "Utility Flashlight",
            3 => "High-Cap Power Cell",
            4 => "Sector Access Keycard",
            else => "Empty Slot",
        };
    }

    fn refreshAllTexts(self: *UiShowcaseState) !void {
        var buf: [160]u8 = undefined;

        const credits_msg = try std.fmt.bufPrint(&buf, "{s}: {d}", .{
            self.loc.lookup("hud.credits"),
            self.credits,
        });
        try self.tree.setText(self.hud_status_idx, credits_msg);

        const sta_msg = try std.fmt.bufPrint(&buf, "STA {d}%", .{self.stamina});
        try self.tree.setText(self.stamina_label_idx, sta_msg);
        const sta_ratio = std.math.clamp(@as(f32, @floatFromInt(self.stamina)) / 100.0, 0.0, 1.0);
        self.tree.nodes.items[self.stamina_fill_idx].style.width_spec = .{ .px = STAMINA_TRACK_INNER_W * sta_ratio };

        try self.tree.setText(self.hud_lang_btn_idx, if (self.compact_locale) "Mode: Compact (L)" else "Mode: Full (L)");

        for (0..INVENTORY_SLOTS) |i| {
            const id = self.inventory_items[i];
            const txt = if (id == 0)
                try std.fmt.bufPrint(&buf, "{d}", .{i + 1})
            else
                try std.fmt.bufPrint(&buf, "{s}", .{self.itemName(id)[0..@min(self.itemName(id).len, 7)]});
            try self.tree.setText(self.slot_nodes[i], txt);
            const node = &self.tree.nodes.items[self.slot_nodes[i]];
            if (id != 0) {
                node.style.bg_color = .{ .r = 0.14, .g = 0.34, .b = 0.30, .a = 1.0 };
                node.style.hover_bg_color = .{ .r = 0.20, .g = 0.45, .b = 0.39, .a = 1.0 };
                node.style.border_color = .{ .r = 0.28, .g = 0.62, .b = 0.52, .a = 0.95 };
                node.style.hover_border_color = .{ .r = 0.48, .g = 0.88, .b = 0.74, .a = 1.0 };
                node.style.text_color = c_text_primary;
            } else {
                node.style.bg_color = .{ .r = 0.12, .g = 0.145, .b = 0.205, .a = 1.0 };
                node.style.hover_bg_color = .{ .r = 0.17, .g = 0.205, .b = 0.29, .a = 1.0 };
                node.style.border_color = .{ .r = 0.20, .g = 0.24, .b = 0.33, .a = 0.85 };
                node.style.hover_border_color = .{ .r = 0.42, .g = 0.62, .b = 0.92, .a = 1.0 };
                node.style.text_color = c_text_muted;
            }
        }

        for (0..CONTAINER_SLOTS) |i| {
            const id = self.container_items[i];
            const txt = if (id == 0)
                try std.fmt.bufPrint(&buf, "Box {d}", .{i + 1})
            else
                try std.fmt.bufPrint(&buf, "{s}", .{self.itemName(id)});
            try self.tree.setText(self.container_nodes[i], txt);
            const node = &self.tree.nodes.items[self.container_nodes[i]];
            if (id != 0) {
                node.style.bg_color = .{ .r = 0.34, .g = 0.24, .b = 0.15, .a = 1.0 };
                node.style.hover_bg_color = .{ .r = 0.44, .g = 0.32, .b = 0.20, .a = 1.0 };
                node.style.border_color = .{ .r = 0.72, .g = 0.52, .b = 0.26, .a = 0.95 };
                node.style.hover_border_color = .{ .r = 0.96, .g = 0.74, .b = 0.38, .a = 1.0 };
                node.style.text_color = c_text_primary;
            } else {
                node.style.bg_color = .{ .r = 0.15, .g = 0.135, .b = 0.125, .a = 1.0 };
                node.style.hover_bg_color = .{ .r = 0.23, .g = 0.20, .b = 0.17, .a = 1.0 };
                node.style.border_color = .{ .r = 0.35, .g = 0.28, .b = 0.22, .a = 0.85 };
                node.style.hover_border_color = .{ .r = 0.85, .g = 0.66, .b = 0.38, .a = 1.0 };
                node.style.text_color = c_text_muted;
            }
        }

        const win = ui_core.binding.VirtualGridWindow.compute(CATALOG_TOTAL_ITEMS, 1, 40.0, self.catalog_scroll_y, 280.0, 0);
        const cat_hdr = try std.fmt.bufPrint(&buf, "{s} (#{d}..#{d} / 10000)", .{
            self.loc.lookup("catalog.title"),
            win.start_index + 1,
            @min(CATALOG_TOTAL_ITEMS, win.start_index + CATALOG_VISIBLE_ROWS),
        });
        try self.tree.setText(self.catalog_title_idx, cat_hdr);
        for (0..CATALOG_VISIBLE_ROWS) |r| {
            const item_idx = win.start_index + r;
            if (item_idx < CATALOG_TOTAL_ITEMS) {
                const cost = 15 + (item_idx % 20) * 5;
                const row_txt = try std.fmt.bufPrint(&buf, "Catalog Item #{d}   -   {d} CR", .{ item_idx + 1, cost });
                try self.tree.setText(self.catalog_row_nodes[r], row_txt);
                self.tree.nodes.items[self.catalog_row_nodes[r]].user_tag = @intCast(cost);
            }
        }

        const msg_key = if ((self.message_page % 2) == 0) "msg.welcome" else "msg.hint";
        var lines: std.ArrayList([]const u8) = .empty;
        defer lines.deinit(self.allocator);
        try self.tree.wrapText(self.allocator, self.loc.lookup(msg_key), 740.0, 1.65, &lines);
        var joined: std.Io.Writer.Allocating = .init(self.allocator);
        defer joined.deinit();
        for (lines.items, 0..) |ln, li| {
            if (li > 0) try joined.writer.writeByte('\n');
            try joined.writer.writeAll(ln);
        }
        try self.tree.setText(self.message_text_idx, joined.written());
        try self.tree.setText(self.modal_motion_idx, if (self.transitions.reduced_motion) "Reduced Motion: ON" else "Reduced Motion: OFF");
    }

    fn toggleModal(self: *UiShowcaseState) !void {
        self.modal_open = !self.modal_open;
        self.tree.nodes.items[self.modal_backdrop_idx].style.visible = self.modal_open;
        if (self.modal_open) {
            const prev_focus = if (self.tree.focused_node) |fi| self.tree.idOf(fi) else null;
            try self.focus_stack.pushModal(self.allocator, self.tree.idOf(self.modal_root_idx).?, prev_focus);
            self.tree.nodes.items[self.modal_root_idx].style.visible = true;
            if (self.tree.focused_node) |old| self.tree.nodes.items[old].focused = false;
            self.tree.focused_node = self.modal_resume_idx;
            self.tree.nodes.items[self.modal_resume_idx].focused = true;

            try self.transitions.start(.{
                .node = self.tree.idOf(self.modal_backdrop_idx).?,
                .duration_s = 0.22,
                .from_alpha = 0.0,
                .to_alpha = 0.74,
                .from_color = .{ .r = 0.02, .g = 0.03, .b = 0.06, .a = 0.0 },
                .to_color = .{ .r = 0.02, .g = 0.03, .b = 0.06, .a = 0.74 },
            });
            try self.transitions.start(.{
                .node = self.tree.idOf(self.modal_root_idx).?,
                .duration_s = 0.25,
                .from_alpha = 0.0,
                .to_alpha = 0.98,
                .from_color = .{ .r = 0.095, .g = 0.115, .b = 0.17, .a = 0.0 },
                .to_color = .{ .r = 0.095, .g = 0.115, .b = 0.17, .a = 0.98 },
            });
        } else {
            self.tree.nodes.items[self.modal_root_idx].style.visible = false;
            if (self.focus_stack.popModal()) |prev_id| {
                if (self.tree.resolveId(prev_id)) |idx| {
                    self.tree.focused_node = idx;
                    self.tree.nodes.items[idx].focused = true;
                }
            }
        }
        self.tree.markLayoutDirty();
    }
};

fn validateItemDrop(ctx: ?*anyopaque, payload: ui_core.drag_drop.DragPayload, target_id: ui_core.UiNodeId) bool {
    const st: *UiShowcaseState = @ptrCast(@alignCast(ctx.?));
    const target_idx = st.tree.resolveId(target_id) orelse return false;

    for (0..CONTAINER_SLOTS) |ci| {
        if (st.container_nodes[ci] == target_idx and st.container_items[ci] == 0) {
            st.container_items[ci] = payload.item_id;
            if (payload.user_data == 0 and payload.source_slot < INVENTORY_SLOTS) {
                st.inventory_items[payload.source_slot] = 0;
            } else if (payload.user_data == 1 and payload.source_slot < CONTAINER_SLOTS) {
                st.container_items[payload.source_slot] = 0;
            }
            return true;
        }
    }
    for (0..INVENTORY_SLOTS) |bi| {
        if (st.slot_nodes[bi] == target_idx and st.inventory_items[bi] == 0) {
            st.inventory_items[bi] = payload.item_id;
            if (payload.user_data == 0 and payload.source_slot < INVENTORY_SLOTS) {
                st.inventory_items[payload.source_slot] = 0;
            } else if (payload.user_data == 1 and payload.source_slot < CONTAINER_SLOTS) {
                st.container_items[payload.source_slot] = 0;
            }
            return true;
        }
    }
    return false;
}

fn onUiAction(user_ctx: ?*anyopaque, ev: engine.EventEnvelope) void {
    const st: *UiShowcaseState = @ptrCast(@alignCast(user_ctx orelse return));
    if (std.mem.eql(u8, ev.payload, "hud.toggle_lang")) {
        st.compact_locale = !st.compact_locale;
        st.loc.setLocale(if (st.compact_locale) "en-compact" else "en") catch {};
        st.refreshAllTexts() catch {};
    } else if (std.mem.eql(u8, ev.payload, "hud.pause") or std.mem.eql(u8, ev.payload, "modal.resume")) {
        st.toggleModal() catch {};
    } else if (std.mem.eql(u8, ev.payload, "modal.motion")) {
        st.transitions.reduced_motion = !st.transitions.reduced_motion;
        st.refreshAllTexts() catch {};
    } else if (std.mem.eql(u8, ev.payload, "msg.next")) {
        st.message_page += 1;
        st.refreshAllTexts() catch {};
    } else if (std.mem.startsWith(u8, ev.payload, "catalog.buy.")) {
        const idx = std.fmt.parseInt(usize, ev.payload["catalog.buy.".len..], 10) catch return;
        if (idx < CATALOG_VISIBLE_ROWS) {
            const cost: i64 = @intCast(st.tree.nodes.items[st.catalog_row_nodes[idx]].user_tag);
            if (st.credits >= cost) {
                st.credits -= cost;
                st.stamina = @min(@as(i64, 100), st.stamina + 2);
                st.refreshAllTexts() catch {};
            }
        }
    }
}

fn uiUpdateSystem(ctx: *engine.SystemContext) !void {
    const st = ctx.resources.get(UiShowcaseState) orelse return;
    const dt: f32 = @floatCast(ctx.dt);

    if (st.input.wasKeyPressed(41)) { // Esc
        try st.toggleModal();
    }
    if (!ui_core.focus.inputConsumed(st.tree) and st.input.wasKeyPressed(15)) { // L
        st.compact_locale = !st.compact_locale;
        try st.loc.setLocale(if (st.compact_locale) "en-compact" else "en");
        try st.refreshAllTexts();
    }

    // Textbox input parity
    if (st.input.last_text_len > 0) {
        _ = try st.tree.handleTextInput(st.input.last_text[0..st.input.last_text_len]);
    }
    if (st.input.wasKeyPressed(42)) { // Backspace
        _ = try st.tree.handleBackspace();
    }

    // Virtualized list mouse-wheel scrolling
    if (!ui_core.focus.inputConsumed(st.tree) and st.input.scroll_y != 0.0) {
        st.catalog_scroll_y = std.math.clamp(st.catalog_scroll_y - st.input.scroll_y * 40.0, 0.0, 40.0 * @as(f32, @floatFromInt(CATALOG_TOTAL_ITEMS - CATALOG_VISIBLE_ROWS)));
        try st.refreshAllTexts();
    }

    // Arrow-key directional navigation
    const dir_opt: ?ui_core.focus.FocusDirection = if (st.input.wasKeyPressed(79))
        .right
    else if (st.input.wasKeyPressed(80))
        .left
    else if (st.input.wasKeyPressed(81))
        .down
    else if (st.input.wasKeyPressed(82))
        .up
    else
        null;
    if (dir_opt) |dir| {
        if (ui_core.focus.navigateDirectional(st.tree, st.tree.focused_node, dir)) |next_idx| {
            if (st.tree.focused_node) |old| st.tree.nodes.items[old].focused = false;
            st.tree.focused_node = next_idx;
            st.tree.nodes.items[next_idx].focused = true;
            st.tree.markPaintDirty();
        }
    }

    const px = window_sdl3.pixelSize(st.app);
    const dpi: f32 = if (px) |p| (if (p.dpi_scale > 0.0) p.dpi_scale else 1.0) else 1.0;
    const log_w: f32 = if (px) |p| @as(f32, @floatFromInt(p.width)) / dpi else 1280.0;
    const log_h: f32 = if (px) |p| @as(f32, @floatFromInt(p.height)) / dpi else 720.0;

    // Keep fullscreen modal backdrop sized to current logical viewport.
    const backdrop = &st.tree.nodes.items[st.modal_backdrop_idx];
    backdrop.style.width_spec = .{ .px = log_w };
    backdrop.style.height_spec = .{ .px = log_h };

    // Live hover tracking for buttons, slots, container zones, and inputs.
    _ = st.tree.updatePointer(
        st.input.mouse_x,
        st.input.mouse_y,
        st.input.isMouseDown(.left),
        st.input.wasMouseClicked(.left),
        st.input.wasMouseReleased(.left),
    );

    const hit = st.tree.hitTest(st.input.mouse_x, st.input.mouse_y);
    const hovered_id = if (hit) |h_idx| st.tree.idOf(h_idx) else null;

    if (st.input.wasMouseClicked(.left)) {
        if (hit) |h_idx| {
            var started_drag = false;
            for (0..INVENTORY_SLOTS) |bi| {
                if (st.slot_nodes[bi] == h_idx and st.inventory_items[bi] != 0) {
                    st.drag_drop.beginDrag(st.tree.idOf(h_idx).?, .{
                        .source_slot = @intCast(bi),
                        .item_id = st.inventory_items[bi],
                        .user_data = 0,
                    }, st.input.mouse_x, st.input.mouse_y);
                    started_drag = true;
                    break;
                }
            }
            if (!started_drag) {
                for (0..CONTAINER_SLOTS) |ci| {
                    if (st.container_nodes[ci] == h_idx and st.container_items[ci] != 0) {
                        st.drag_drop.beginDrag(st.tree.idOf(h_idx).?, .{
                            .source_slot = @intCast(ci),
                            .item_id = st.container_items[ci],
                            .user_data = 1,
                        }, st.input.mouse_x, st.input.mouse_y);
                        started_drag = true;
                        break;
                    }
                }
            }
            if (!started_drag) {
                _ = st.tree.handlePointerClick(st.input.mouse_x, st.input.mouse_y, ctx.events);
            }
        }
    } else if (st.drag_drop.active) {
        st.drag_drop.updateDrag(st.input.mouse_x, st.input.mouse_y, hovered_id);
        st.drag_drop.validateAlive(st.tree);
        if (st.input.wasMouseReleased(.left)) {
            if (hovered_id) |tgt_id| {
                if (st.drag_drop.drop(st.tree, tgt_id, validateItemDrop, st)) {
                    try st.refreshAllTexts();
                }
            } else {
                st.drag_drop.cancelDrag();
            }
        }
    }

    const badge = &st.tree.nodes.items[st.drag_badge_idx];
    badge.style.visible = st.drag_drop.active;
    if (st.drag_drop.active) {
        badge.style.left = st.drag_drop.pointer_x + 12.0;
        badge.style.top = st.drag_drop.pointer_y + 12.0;
        try st.tree.setText(st.drag_badge_idx, st.itemName(st.drag_drop.payload.item_id));
        st.tree.markLayoutDirty();
    }

    var tip_hover_id: ?ui_core.UiNodeId = null;
    var tip_item: u64 = 0;
    if (hit) |h_idx| {
        for (0..INVENTORY_SLOTS) |bi| {
            if (st.slot_nodes[bi] == h_idx and st.inventory_items[bi] != 0) {
                tip_hover_id = hovered_id;
                tip_item = st.inventory_items[bi];
                break;
            }
        }
        if (tip_hover_id == null) {
            for (0..CONTAINER_SLOTS) |ci| {
                if (st.container_nodes[ci] == h_idx and st.container_items[ci] != 0) {
                    tip_hover_id = hovered_id;
                    tip_item = st.container_items[ci];
                    break;
                }
            }
        }
    }
    st.tooltip.update(tip_hover_id, dt, st.input.mouse_x, st.input.mouse_y, 240.0, 36.0, log_w, log_h);
    const tip_node = &st.tree.nodes.items[st.tooltip_idx];
    tip_node.style.visible = st.tooltip.visible and !st.drag_drop.active and !st.modal_open;
    if (tip_node.style.visible) {
        tip_node.style.left = st.tooltip.x;
        tip_node.style.top = st.tooltip.y;
        try st.tree.setText(st.tooltip_idx, UiShowcaseState.itemFullTitle(tip_item));
        st.tree.markLayoutDirty();
    }

    if (st.modal_open and !st.transitions.reduced_motion) {
        st.wheel_hue = @mod(st.wheel_hue + dt * 45.0, 360.0);
        st.tree.nodes.items[st.modal_wheel_idx].paint_extra = .{
            .color_wheel = .{ .hue_deg = st.wheel_hue, .ring_width = 10.0 },
        };
    }

    st.transitions.step(st.tree, dt);
    st.tree.setViewport(log_w, log_h, dpi);
    st.tree.layoutIfDirty(log_w, log_h);
}

fn uiRenderSystem(ctx: *engine.SystemContext) !void {
    const st = ctx.resources.get(UiShowcaseState) orelse return;
    st.cmds.clearRetainingCapacity();

    try st.cmds.append(st.app.allocator, .{ .clear = c_canvas });
    try st.tree.paint(st.app.allocator, &st.cmds);
    st.tree.clearDirtyFlags();

    try st.gfx.beginFrame(st.rt);
    try st.gfx.submitDrawCommands(st.rt, st.cmds.items);
    _ = try st.gfx.present(st.rt);
}

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer {
        if (gpa.deinit() == .leak) std.debug.print("[visual-ui] WARNING: memory leak detected\n", .{});
    }
    const allocator = gpa.allocator();

    var app = engine.App.init(allocator, .{});
    defer app.deinit();

    try zengy.bootstrap.registerModules(&app, .{
        .profile = .desktop,
        .renderer = .{ .ui = false },
    });

    try app.resources.insert(window_sdl3.WindowConfig, .{
        .title = "Zengy - Visual UI Framework Showcase",
        .width = 1280,
        .height = 720,
        .resizable = true,
    });

    try app.scheduler.addSystem(.{ .name = "visual_ui.update", .stage = .update, .run = uiUpdateSystem });
    try app.scheduler.addSystem(.{ .name = "visual_ui.render", .stage = .render_extract, .run = uiRenderSystem });

    try app.initialize();

    const i_entry = try app.services.getService("engine.input", 1);
    const input: *window.InputService = @ptrCast(@alignCast(@constCast(i_entry.api_ptr)));
    const g_entry = try app.services.getService("engine.graphics.device", 1);
    const gfx: *graphics.GraphicsDeviceService = @ptrCast(@alignCast(@constCast(g_entry.api_ptr)));
    const u_entry = try app.services.getService("engine.ui.tree", 1);
    const tree: *ui_core.UiTree = @ptrCast(@alignCast(@constCast(u_entry.api_ptr)));

    var loc = try ui_core.localization.LocalizationTable.init(allocator, "en", "en");
    defer loc.deinit();
    try loc.put("en", "hud.credits", "Credits");
    try loc.put("en-compact", "hud.credits", "CR");
    try loc.put("en", "catalog.title", "Virtual Catalog");
    try loc.put("en-compact", "catalog.title", "Catalog");
    try loc.put("en", "msg.welcome", "Drag items between the 8x5 Inventory Grid and Container zones, click catalog rows to purchase, scroll the 10k virtual list, or press Esc for the modal overlay.");
    try loc.put("en-compact", "msg.welcome", "Drag Grid -> Container | Scroll 10k catalog | Esc: modal overlay.");
    try loc.put("en", "msg.hint", "Use arrow keys for directional focus navigation, hover slots for tooltips, and press L to toggle display preset.");
    try loc.put("en-compact", "msg.hint", "Arrows: focus | Hover: tooltip | L: preset.");

    // 1. Anchored Top HUD Bar with Icon, Credits, Gradient Stamina Bar, Action Pills, and Search Input
    const hud = try tree.createNode(null, .{
        .id = "hud",
        .kind = .panel,
        .style = .{
            .position = .absolute,
            .anchor = .top_left,
            .left = 20,
            .top = 14,
            .direction = .row,
            .align_items = .center,
            .gap = 12,
            .padding_edges = ui_core.Edges.xy(14, 8),
            .width_spec = .{ .px = 1240 },
            .height_spec = .{ .px = 52 },
            .min_height = 52,
            .bg_color = c_surface,
            .border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 10, 10, 10, 10 },
        },
    });
    _ = try tree.createNode(hud, .{
        .id = "hud_icon",
        .kind = .panel,
        .paint_extra = .{ .icon = .{ .kind = .grid_2x2, .size = 18, .color = c_accent_cyan } },
        .style = .{ .width_spec = .{ .px = 24 }, .height_spec = .{ .px = 24 }, .min_height = 24, .padding = 0, .bg_color = c_clear },
    });
    const hud_status_idx = try tree.createNode(hud, .{
        .id = "hud_status",
        .kind = .label,
        .style = .{ .width_spec = .{ .px = 165 }, .height_spec = .{ .px = 30 }, .min_height = 30, .padding = 0, .bg_color = c_clear, .font_scale = 1.8, .text_color = c_text_primary },
    });
    const stamina_label_idx = try tree.createNode(hud, .{
        .id = "sta_label",
        .kind = .label,
        .style = .{ .width_spec = .{ .px = 86 }, .height_spec = .{ .px = 30 }, .min_height = 30, .padding = 0, .bg_color = c_clear, .font_scale = 1.6, .text_align = .right, .text_color = c_text_muted },
    });
    const stamina_track = try tree.createNode(hud, .{
        .id = "sta_track",
        .kind = .panel,
        .style = .{
            .width_spec = .{ .px = 130 },
            .height_spec = .{ .px = 16 },
            .min_height = 16,
            .padding = 2,
            .bg_color = c_surface_inset,
            .border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 8, 8, 8, 8 },
        },
    });
    const stamina_fill_idx = try tree.createNode(stamina_track, .{
        .id = "sta_fill",
        .kind = .panel,
        .paint_extra = .{ .gradient = .{
            .kind = .linear_horizontal,
            .stops = .{
                .{ .r = 0.16, .g = 0.68, .b = 0.54, .a = 1.0 },
                .{ .r = 0.34, .g = 0.90, .b = 0.64, .a = 1.0 },
                .{ .r = 0.34, .g = 0.90, .b = 0.64, .a = 1.0 },
                .{ .r = 0.16, .g = 0.68, .b = 0.54, .a = 1.0 },
            },
        } },
        .style = .{
            .width_spec = .{ .px = STAMINA_TRACK_INNER_W },
            .height_spec = .{ .px = 10 },
            .min_height = 10,
            .padding = 0,
            .bg_color = c_clear,
            .corner_radii = .{ 5, 5, 5, 5 },
        },
    });
    const hud_lang_btn_idx = try tree.createNode(hud, .{
        .id = "hud_lang",
        .kind = .button,
        .action = "hud.toggle_lang",
        .focusable = true,
        .style = .{
            .width_spec = .{ .px = 180 },
            .height_spec = .{ .px = 34 },
            .min_height = 34,
            .text_align = .center,
            .font_scale = 1.55,
            .bg_color = .{ .r = 0.14, .g = 0.26, .b = 0.44, .a = 1.0 },
            .hover_bg_color = .{ .r = 0.20, .g = 0.36, .b = 0.60, .a = 1.0 },
            .border_color = .{ .r = 0.28, .g = 0.48, .b = 0.76, .a = 0.85 },
            .hover_border_color = .{ .r = 0.48, .g = 0.74, .b = 1.0, .a = 1.0 },
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 8, 8, 8, 8 },
        },
    });
    _ = try tree.createNode(hud, .{
        .id = "hud_pause",
        .kind = .button,
        .text = "Pause (Esc)",
        .action = "hud.pause",
        .focusable = true,
        .style = .{
            .width_spec = .{ .px = 140 },
            .height_spec = .{ .px = 34 },
            .min_height = 34,
            .text_align = .center,
            .font_scale = 1.55,
            .bg_color = .{ .r = 0.28, .g = 0.20, .b = 0.40, .a = 1.0 },
            .hover_bg_color = .{ .r = 0.38, .g = 0.28, .b = 0.56, .a = 1.0 },
            .border_color = .{ .r = 0.44, .g = 0.32, .b = 0.62, .a = 0.85 },
            .hover_border_color = .{ .r = 0.68, .g = 0.52, .b = 0.92, .a = 1.0 },
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 8, 8, 8, 8 },
        },
    });

    try ui_markup.parseIntoTree(allocator,
        \\<panel id="markup_box">
        \\  <text-input id="search_input">Type filter...</text-input>
        \\</panel>
    , tree);
    if (tree.findById("markup_box")) |mb| {
        tree.nodes.items[mb].style.position = .absolute;
        tree.nodes.items[mb].style.left = 835;
        tree.nodes.items[mb].style.top = 22;
        tree.nodes.items[mb].style.width_spec = .{ .px = 410 };
        tree.nodes.items[mb].style.height_spec = .{ .px = 36 };
        tree.nodes.items[mb].style.min_height = 36;
        tree.nodes.items[mb].style.padding = 0;
        tree.nodes.items[mb].style.bg_color = c_clear;
    }
    if (tree.findById("search_input")) |si| {
        const s_node = &tree.nodes.items[si];
        s_node.style.height_spec = .{ .px = 36 };
        s_node.style.min_height = 36;
        s_node.style.padding_edges = ui_core.Edges.xy(12, 8);
        s_node.style.font_scale = 1.55;
        s_node.style.bg_color = c_surface_inset;
        s_node.style.hover_bg_color = .{ .r = 0.08, .g = 0.10, .b = 0.15, .a = 1.0 };
        s_node.style.border_color = c_surface_border;
        s_node.style.hover_border_color = c_accent_cyan;
        s_node.style.border_widths = .{ 1, 1, 1, 1 };
        s_node.style.corner_radii = .{ 8, 8, 8, 8 };
    }

    // 2. Left Card: Inventory 8x5 Grid + Container Drop Zones
    const inv_panel = try tree.createNode(null, .{
        .id = "inv_panel",
        .kind = .panel,
        .style = .{
            .position = .absolute,
            .left = 20,
            .top = 80,
            .width_spec = .{ .px = 684 },
            .height_spec = .{ .px = 412 },
            .padding = 16,
            .gap = 10,
            .bg_color = c_surface,
            .border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 12, 12, 12, 12 },
        },
    });
    _ = try tree.createNode(inv_panel, .{
        .id = "inv_title",
        .kind = .label,
        .text = "Inventory (8x5 Grid)  -  Click & Drag Items",
        .style = .{ .min_height = 24, .padding = 0, .bg_color = c_clear, .font_scale = 1.85, .text_color = c_text_primary },
    });
    const inv_grid = try tree.createNode(inv_panel, .{
        .id = "inv_grid",
        .kind = .panel,
        .style = .{
            .layout_mode = .grid,
            .grid = .{ .columns = 8, .column_gap = 6, .row_gap = 6, .cell_width = 76, .cell_height = 46 },
            .width_spec = .{ .px = 652 },
            .height_spec = .{ .px = 258 },
            .padding = 0,
            .bg_color = c_clear,
        },
    });
    var slot_nodes: [INVENTORY_SLOTS]usize = undefined;
    for (0..INVENTORY_SLOTS) |i| {
        var name_buf: [24]u8 = undefined;
        const name = try std.fmt.bufPrint(&name_buf, "slot_{d}", .{i});
        slot_nodes[i] = try tree.createNode(inv_grid, .{
            .id = name,
            .kind = .button,
            .focusable = true,
            .style = .{
                .min_height = 46,
                .font_scale = 1.45,
                .text_align = .center,
                .border_widths = .{ 1, 1, 1, 1 },
                .corner_radii = .{ 6, 6, 6, 6 },
            },
        });
    }
    _ = try tree.createNode(inv_panel, .{
        .id = "container_title",
        .kind = .label,
        .text = "Quick Container Drop Zones",
        .style = .{ .min_height = 20, .padding = 0, .bg_color = c_clear, .font_scale = 1.5, .text_color = c_text_muted },
    });
    const container_row = try tree.createNode(inv_panel, .{
        .id = "container_row",
        .kind = .panel,
        .style = .{ .direction = .row, .gap = 10, .width_spec = .{ .px = 652 }, .height_spec = .{ .px = 50 }, .padding = 0, .bg_color = c_clear },
    });
    var container_nodes: [CONTAINER_SLOTS]usize = undefined;
    for (0..CONTAINER_SLOTS) |i| {
        var name_buf: [24]u8 = undefined;
        const name = try std.fmt.bufPrint(&name_buf, "box_{d}", .{i});
        container_nodes[i] = try tree.createNode(container_row, .{
            .id = name,
            .kind = .button,
            .focusable = true,
            .style = .{
                .width_spec = .{ .px = 155 },
                .height_spec = .{ .px = 46 },
                .min_height = 46,
                .font_scale = 1.55,
                .text_align = .center,
                .border_widths = .{ 1, 1, 1, 1 },
                .corner_radii = .{ 8, 8, 8, 8 },
            },
        });
    }

    // 3. Right Card: Virtualized Catalog (10,000 Logical Items)
    const catalog_panel = try tree.createNode(null, .{
        .id = "catalog_panel",
        .kind = .panel,
        .style = .{
            .position = .absolute,
            .left = 720,
            .top = 80,
            .width_spec = .{ .px = 540 },
            .height_spec = .{ .px = 412 },
            .padding = 16,
            .gap = 8,
            .bg_color = c_surface,
            .border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 12, 12, 12, 12 },
        },
    });
    const catalog_title_idx = try tree.createNode(catalog_panel, .{
        .id = "catalog_title",
        .kind = .label,
        .style = .{ .min_height = 28, .padding = 0, .bg_color = c_clear, .font_scale = 1.85, .text_color = c_text_primary },
    });
    var catalog_row_nodes: [CATALOG_VISIBLE_ROWS]usize = undefined;
    for (0..CATALOG_VISIBLE_ROWS) |r| {
        var id_buf: [24]u8 = undefined;
        var act_buf: [24]u8 = undefined;
        const id_s = try std.fmt.bufPrint(&id_buf, "cat_row_{d}", .{r});
        const act_s = try std.fmt.bufPrint(&act_buf, "catalog.buy.{d}", .{r});
        catalog_row_nodes[r] = try tree.createNode(catalog_panel, .{
            .id = id_s,
            .kind = .button,
            .action = act_s,
            .focusable = true,
            .style = .{
                .min_height = 40,
                .font_scale = 1.55,
                .text_align = .center,
                .bg_color = .{ .r = 0.13, .g = 0.17, .b = 0.24, .a = 1.0 },
                .hover_bg_color = .{ .r = 0.19, .g = 0.27, .b = 0.39, .a = 1.0 },
                .border_color = .{ .r = 0.22, .g = 0.28, .b = 0.38, .a = 0.85 },
                .hover_border_color = c_accent_cyan,
                .border_widths = .{ 1, 1, 1, 1 },
                .corner_radii = .{ 6, 6, 6, 6 },
            },
        });
    }

    // 4. Anchored Bottom Message Card with Icon, Wrapped UTF-8 Copy, and Centered Action Pill
    const msg_panel = try tree.createNode(null, .{
        .id = "msg_panel",
        .kind = .panel,
        .style = .{
            .position = .absolute,
            .anchor = .bottom_center,
            .bottom = 18,
            .width_spec = .{ .px = 820 },
            .height_spec = .{ .px = 178 },
            .padding = 16,
            .gap = 10,
            .bg_color = c_surface,
            .border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 12, 12, 12, 12 },
        },
    });
    const msg_hdr = try tree.createNode(msg_panel, .{
        .id = "msg_hdr",
        .kind = .panel,
        .style = .{ .direction = .row, .align_items = .center, .gap = 8, .height_spec = .{ .px = 24 }, .min_height = 24, .padding = 0, .bg_color = c_clear },
    });
    _ = try tree.createNode(msg_hdr, .{
        .id = "msg_icon",
        .kind = .panel,
        .paint_extra = .{ .icon = .{ .kind = .info, .size = 18, .color = c_accent_cyan } },
        .style = .{ .width_spec = .{ .px = 20 }, .height_spec = .{ .px = 20 }, .min_height = 20, .padding = 0, .bg_color = c_clear },
    });
    _ = try tree.createNode(msg_hdr, .{
        .id = "msg_hdr_lbl",
        .kind = .label,
        .text = "Interactive System Tips",
        .style = .{ .height_spec = .{ .px = 24 }, .min_height = 24, .padding = 0, .bg_color = c_clear, .font_scale = 1.7, .text_color = c_text_primary },
    });
    const message_text_idx = try tree.createNode(msg_panel, .{
        .id = "msg_text",
        .kind = .label,
        .style = .{
            .min_height = 64,
            .padding = 12,
            .font_scale = 1.65,
            .bg_color = c_surface_inset,
            .border_color = .{ .r = 0.15, .g = 0.19, .b = 0.26, .a = 0.75 },
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 8, 8, 8, 8 },
        },
    });
    const msg_actions = try tree.createNode(msg_panel, .{
        .id = "msg_actions",
        .kind = .panel,
        .style = .{ .direction = .row, .justify_content = .center, .height_spec = .{ .px = 38 }, .min_height = 38, .padding = 0, .bg_color = c_clear },
    });
    _ = try tree.createNode(msg_actions, .{
        .id = "msg_next",
        .kind = .button,
        .text = "Next Message",
        .action = "msg.next",
        .focusable = true,
        .style = .{
            .width_spec = .{ .px = 210 },
            .height_spec = .{ .px = 36 },
            .min_height = 36,
            .text_align = .center,
            .font_scale = 1.6,
            .bg_color = .{ .r = 0.16, .g = 0.40, .b = 0.32, .a = 1.0 },
            .hover_bg_color = .{ .r = 0.22, .g = 0.54, .b = 0.42, .a = 1.0 },
            .border_color = .{ .r = 0.28, .g = 0.64, .b = 0.50, .a = 0.85 },
            .hover_border_color = .{ .r = 0.48, .g = 0.88, .b = 0.70, .a = 1.0 },
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 8, 8, 8, 8 },
        },
    });

    // 5. Fullscreen Dimmed Backdrop Scrim + Pause Modal (`UiLayer.modal`)
    // Backdrop must be created before `pause_modal` so `activeModalRoot()` selects `pause_modal` first.
    const modal_backdrop_idx = try tree.createNode(null, .{
        .id = "modal_backdrop",
        .kind = .panel,
        .pickable = true,
        .style = .{
            .position = .absolute,
            .layer = .modal,
            .visible = false,
            .left = 0,
            .top = 0,
            .width_spec = .{ .px = 1280 },
            .height_spec = .{ .px = 720 },
            .padding = 0,
            .bg_color = .{ .r = 0.02, .g = 0.03, .b = 0.06, .a = 0.74 },
        },
    });
    const modal_root_idx = try tree.createNode(null, .{
        .id = "pause_modal",
        .kind = .panel,
        .style = .{
            .position = .absolute,
            .layer = .modal,
            .anchor = .center,
            .visible = false,
            .width_spec = .{ .px = 420 },
            .height_spec = .{ .px = 330 },
            .padding = 20,
            .gap = 12,
            .bg_color = .{ .r = 0.095, .g = 0.115, .b = 0.17, .a = 0.98 },
            .border_color = .{ .r = 0.30, .g = 0.44, .b = 0.68, .a = 0.95 },
            .border_widths = .{ 1.5, 1.5, 1.5, 1.5 },
            .corner_radii = .{ 14, 14, 14, 14 },
        },
    });
    const modal_hdr = try tree.createNode(modal_root_idx, .{
        .id = "modal_hdr",
        .kind = .panel,
        .style = .{ .direction = .row, .align_items = .center, .justify_content = .center, .gap = 10, .height_spec = .{ .px = 32 }, .min_height = 32, .padding = 0, .bg_color = c_clear },
    });
    _ = try tree.createNode(modal_hdr, .{
        .id = "modal_icon",
        .kind = .panel,
        .paint_extra = .{ .icon = .{ .kind = .settings, .size = 20, .color = c_accent_cyan } },
        .style = .{ .width_spec = .{ .px = 22 }, .height_spec = .{ .px = 22 }, .min_height = 22, .padding = 0, .bg_color = c_clear },
    });
    _ = try tree.createNode(modal_hdr, .{
        .id = "modal_title",
        .kind = .label,
        .text = "Pause & Settings",
        .style = .{ .width_spec = .{ .px = 220 }, .height_spec = .{ .px = 28 }, .min_height = 28, .padding = 0, .bg_color = c_clear, .font_scale = 2.0, .text_align = .center, .text_color = c_text_primary },
    });
    const modal_resume_idx = try tree.createNode(modal_root_idx, .{
        .id = "modal_resume",
        .kind = .button,
        .text = "Resume (Esc)",
        .action = "modal.resume",
        .focusable = true,
        .style = .{
            .min_height = 42,
            .text_align = .center,
            .font_scale = 1.7,
            .bg_color = .{ .r = 0.16, .g = 0.42, .b = 0.34, .a = 1.0 },
            .hover_bg_color = .{ .r = 0.22, .g = 0.56, .b = 0.44, .a = 1.0 },
            .border_color = .{ .r = 0.30, .g = 0.68, .b = 0.52, .a = 0.90 },
            .hover_border_color = .{ .r = 0.50, .g = 0.92, .b = 0.72, .a = 1.0 },
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 8, 8, 8, 8 },
        },
    });
    const modal_motion_idx = try tree.createNode(modal_root_idx, .{
        .id = "modal_motion",
        .kind = .button,
        .action = "modal.motion",
        .focusable = true,
        .style = .{
            .min_height = 42,
            .text_align = .center,
            .font_scale = 1.7,
            .bg_color = .{ .r = 0.20, .g = 0.27, .b = 0.42, .a = 1.0 },
            .hover_bg_color = .{ .r = 0.27, .g = 0.36, .b = 0.56, .a = 1.0 },
            .border_color = .{ .r = 0.36, .g = 0.48, .b = 0.72, .a = 0.90 },
            .hover_border_color = c_accent_cyan,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 8, 8, 8, 8 },
        },
    });
    const modal_wheel_row = try tree.createNode(modal_root_idx, .{
        .id = "modal_wheel_row",
        .kind = .panel,
        .style = .{
            .direction = .row,
            .align_items = .center,
            .justify_content = .center,
            .gap = 14,
            .height_spec = .{ .px = 104 },
            .min_height = 104,
            .padding = 10,
            .bg_color = c_surface_inset,
            .border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 10, 10, 10, 10 },
        },
    });
    const modal_wheel_idx = try tree.createNode(modal_wheel_row, .{
        .id = "modal_wheel",
        .kind = .panel,
        .paint_extra = .{ .color_wheel = .{ .hue_deg = 210.0, .ring_width = 10.0 } },
        .style = .{ .width_spec = .{ .px = 80 }, .height_spec = .{ .px = 80 }, .min_height = 80, .padding = 0, .bg_color = c_clear },
    });
    _ = try tree.createNode(modal_wheel_row, .{
        .id = "modal_wheel_lbl",
        .kind = .label,
        .text = "HSL Color Wheel\nLive Overlay",
        .style = .{ .width_spec = .{ .px = 230 }, .height_spec = .{ .px = 46 }, .min_height = 46, .padding = 0, .bg_color = c_clear, .font_scale = 1.5, .text_color = c_text_muted },
    });

    // 6. Floating Tooltip & Drag Ghost Badge Overlays (`UiLayer.overlay`)
    const tooltip_idx = try tree.createNode(null, .{
        .id = "tooltip",
        .kind = .panel,
        .pickable = false,
        .style = .{
            .position = .absolute,
            .layer = .overlay,
            .visible = false,
            .width_spec = .{ .px = 240 },
            .height_spec = .{ .px = 36 },
            .min_height = 36,
            .text_align = .center,
            .font_scale = 1.5,
            .bg_color = .{ .r = 0.04, .g = 0.055, .b = 0.09, .a = 0.96 },
            .border_color = .{ .r = 0.88, .g = 0.72, .b = 0.30, .a = 1.0 },
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 6, 6, 6, 6 },
        },
    });
    const drag_badge_idx = try tree.createNode(null, .{
        .id = "drag_badge",
        .kind = .panel,
        .pickable = false,
        .style = .{
            .position = .absolute,
            .layer = .overlay,
            .visible = false,
            .width_spec = .{ .px = 140 },
            .height_spec = .{ .px = 34 },
            .min_height = 34,
            .text_align = .center,
            .font_scale = 1.55,
            .bg_color = .{ .r = 0.18, .g = 0.46, .b = 0.36, .a = 0.95 },
            .border_color = .{ .r = 0.48, .g = 0.90, .b = 0.72, .a = 1.0 },
            .border_widths = .{ 1.5, 1.5, 1.5, 1.5 },
            .corner_radii = .{ 8, 8, 8, 8 },
        },
    });

    const px = window_sdl3.pixelSize(&app);
    const rt = try gfx.createSurface(1, if (px) |p| p.width else 1280, if (px) |p| p.height else 720);

    var state = UiShowcaseState{
        .allocator = allocator,
        .app = &app,
        .gfx = gfx,
        .input = input,
        .tree = tree,
        .rt = rt,
        .cmds = .empty,
        .loc = loc,
        .bindings = ui_core.binding.BindingStore.init(allocator),
        .transitions = ui_core.transitions.TransitionManager.init(allocator),
        .slot_nodes = slot_nodes,
        .container_nodes = container_nodes,
        .catalog_row_nodes = catalog_row_nodes,
        .hud_status_idx = hud_status_idx,
        .stamina_label_idx = stamina_label_idx,
        .stamina_fill_idx = stamina_fill_idx,
        .hud_lang_btn_idx = hud_lang_btn_idx,
        .message_text_idx = message_text_idx,
        .tooltip_idx = tooltip_idx,
        .drag_badge_idx = drag_badge_idx,
        .modal_backdrop_idx = modal_backdrop_idx,
        .modal_root_idx = modal_root_idx,
        .modal_resume_idx = modal_resume_idx,
        .modal_motion_idx = modal_motion_idx,
        .modal_wheel_idx = modal_wheel_idx,
        .catalog_title_idx = catalog_title_idx,
    };
    state.inventory_items[0] = 1;
    state.inventory_items[1] = 2;
    state.inventory_items[2] = 3;
    state.inventory_items[8] = 4;

    try app.resources.insert(UiShowcaseState, state);
    const st_ptr = app.resources.get(UiShowcaseState).?;
    defer {
        st_ptr.cmds.deinit(allocator);
        st_ptr.focus_stack.deinit(allocator);
        st_ptr.bindings.deinit();
        st_ptr.transitions.deinit();
    }
    try st_ptr.refreshAllTexts();
    _ = try app.events.subscribe(9002, "ui.action", onUiAction, st_ptr);

    try window_sdl3.runVisualLoop(&app);
}
