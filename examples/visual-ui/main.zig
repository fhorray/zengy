//! Visual UI Framework Showcase (`examples/visual-ui/main.zig`).
//!
//! Demonstrates Zengy's retained UI capabilities in a live native window:
//!   - Sidebar + Top Tab Bar + Status Toolbar + 2-Column Main Workspace + Tips Banner
//!   - Embedded 64x64 RGBA PNG item & UI icons (`PaintExtra.image` / `DrawCommand.image`)
//!   - Lucide-style vector `IconKind`, gradient progress bar (`gradient_rect`), high-DPI
//!     viewport scaling & `DirtyFlags`
//!   - `ui_markup` HTML-like parser parity + interactive `textbox` with UTF-8 input
//!   - 40-slot Inventory (`LayoutMode.grid`, 8x5) + Bag drop zones with `DragDropState`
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
//!   Left Click & Drag : Drag items between Inventory and Bag slots
//!   Mouse Wheel       : Scroll virtualized 10,000-item catalog
//!   Arrow Keys        : Directional focus navigation
//!   I                 : Add a sample item to the first free inventory slot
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
const png_loader = @import("png_loader.zig");

const INVENTORY_SLOTS = 40;
const CONTAINER_SLOTS = 4;
const CATALOG_VISIBLE_ROWS = 6;
const CATALOG_TOTAL_ITEMS = 10_000;
const STAMINA_TRACK_INNER_W: f32 = 124.0;
const ITEM_KIND_COUNT = 11;

// Emerald-accented dark-slate palette tokens.
const c_canvas = graphics.Color{ .r = 0.038, .g = 0.052, .b = 0.082, .a = 1.0 };
const c_sidebar = graphics.Color{ .r = 0.052, .g = 0.070, .b = 0.105, .a = 1.0 };
const c_surface = graphics.Color{ .r = 0.075, .g = 0.098, .b = 0.142, .a = 1.0 };
const c_surface_inset = graphics.Color{ .r = 0.048, .g = 0.065, .b = 0.098, .a = 1.0 };
const c_surface_border = graphics.Color{ .r = 0.16, .g = 0.21, .b = 0.29, .a = 0.90 };
const c_emerald = graphics.Color{ .r = 0.18, .g = 0.72, .b = 0.48, .a = 1.0 };
const c_emerald_bright = graphics.Color{ .r = 0.34, .g = 0.92, .b = 0.64, .a = 1.0 };
const c_text_primary = graphics.Color{ .r = 0.93, .g = 0.95, .b = 0.99, .a = 1.0 };
const c_text_muted = graphics.Color{ .r = 0.62, .g = 0.70, .b = 0.82, .a = 1.0 };
const c_clear = graphics.Color{ .r = 0, .g = 0, .b = 0, .a = 0 };

const IconTextures = struct {
    items: [ITEM_KIND_COUNT]u64 = @splat(0),
    bag_accent: u64 = 0,
    bag_gold: u64 = 0,
    bag_neutral: u64 = 0,
    credits: u64 = 0,
    lightbulb: u64 = 0,
};

fn uploadEmbeddedPng(app: *engine.App, allocator: std.mem.Allocator, comptime path: []const u8) !u64 {
    const img = try png_loader.decodePngRgba8(allocator, @embedFile(path));
    defer img.deinit(allocator);
    return try graphics.createTextureRgba8(app, img.width, img.height, img.pixels);
}

const UiShowcaseState = struct {
    allocator: std.mem.Allocator,
    app: *engine.App,
    gfx: *graphics.GraphicsDeviceService,
    input: *window.InputService,
    tree: *ui_core.UiTree,
    rt: graphics.RenderTargetHandle,
    frame_arena: std.heap.ArenaAllocator,
    focus_stack: ui_core.focus.FocusStack = .{},
    drag_drop: ui_core.drag_drop.DragDropState = .{},
    tooltip: ui_core.focus.TooltipState = .{ .delay_s = 0.25 },
    loc: ui_core.localization.LocalizationTable,
    bindings: ui_core.binding.BindingStore,
    transitions: ui_core.transitions.TransitionManager,
    toasts: ui_core.router.ToastQueue,
    icons: IconTextures,

    inventory_items: [INVENTORY_SLOTS]u64 = @splat(0),
    container_items: [CONTAINER_SLOTS]u64 = @splat(0),
    slot_nodes: [INVENTORY_SLOTS]usize = undefined,
    container_nodes: [CONTAINER_SLOTS]usize = undefined,
    container_icon_nodes: [CONTAINER_SLOTS]usize = undefined,
    catalog_row_nodes: [CATALOG_VISIBLE_ROWS]usize = undefined,
    catalog_row_icon_nodes: [CATALOG_VISIBLE_ROWS]usize = undefined,
    catalog_row_label_nodes: [CATALOG_VISIBLE_ROWS]usize = undefined,
    catalog_row_price_nodes: [CATALOG_VISIBLE_ROWS]usize = undefined,

    catalog_scroll_y: f32 = 0.0,
    credits: i64 = 1970,
    stamina: i64 = 92,
    wheel_hue: f32 = 155.0,
    next_spawn_item: u64 = 1,
    compact_locale: bool = false,
    modal_open: bool = false,
    show_inspector: bool = false,
    message_page: usize = 0,

    hud_status_idx: usize = 0,
    stamina_label_idx: usize = 0,
    stamina_fill_idx: usize = 0,
    top_preset_btn_idx: usize = 0,
    message_text_idx: usize = 0,
    tooltip_idx: usize = 0,
    drag_badge_idx: usize = 0,
    drag_badge_icon_idx: usize = 0,
    modal_backdrop_idx: usize = 0,
    modal_root_idx: usize = 0,
    modal_resume_idx: usize = 0,
    modal_motion_idx: usize = 0,
    modal_wheel_idx: usize = 0,
    catalog_title_idx: usize = 0,
    toast_banner_idx: usize = 0,

    fn itemName(self: *const UiShowcaseState, id: u64) []const u8 {
        return switch (id) {
            1 => if (self.compact_locale) "APL" else "Apple",
            2 => if (self.compact_locale) "WOD" else "Wood",
            3 => if (self.compact_locale) "STN" else "Stone",
            4 => if (self.compact_locale) "ING" else "Ingot",
            5 => if (self.compact_locale) "LEF" else "Leaf",
            6 => if (self.compact_locale) "CRY" else "Crystal",
            7 => if (self.compact_locale) "POT" else "Potion",
            8 => if (self.compact_locale) "TRC" else "Torch",
            9 => if (self.compact_locale) "MED" else "Medkit",
            10 => if (self.compact_locale) "CEL" else "Cell",
            11 => if (self.compact_locale) "KEY" else "Keycard",
            else => "--",
        };
    }

    fn itemFullTitle(id: u64) []const u8 {
        return switch (id) {
            1 => "Fresh Apple (+10 STA)",
            2 => "Timber Bundle (Resource)",
            3 => "Quarry Stone (Resource)",
            4 => "Refined Metal Ingot",
            5 => "Botanical Leaf",
            6 => "Resonant Purple Crystal",
            7 => "Elixir Vial (+30 STA)",
            8 => "Field Torch (Tool)",
            9 => "Field Medkit (+25 HP)",
            10 => "High-Cap Power Cell",
            11 => "Sector Access Keycard",
            else => "Empty Slot",
        };
    }

    fn itemTex(self: *const UiShowcaseState, id: u64) u64 {
        if (id >= 1 and id <= ITEM_KIND_COUNT) {
            return self.icons.items[id - 1];
        }
        return 0;
    }

    fn addSampleItem(self: *UiShowcaseState) !void {
        for (0..INVENTORY_SLOTS) |i| {
            if (self.inventory_items[i] == 0) {
                self.inventory_items[i] = self.next_spawn_item;
                self.next_spawn_item = (self.next_spawn_item % ITEM_KIND_COUNT) + 1;
                try self.refreshAllTexts();
                return;
            }
        }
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

        try self.tree.setText(self.top_preset_btn_idx, if (self.compact_locale) "Presets: Compact" else "Presets: Full");

        for (0..INVENTORY_SLOTS) |i| {
            const id = self.inventory_items[i];
            const node = &self.tree.nodes.items[self.slot_nodes[i]];
            if (id != 0) {
                try self.tree.setText(self.slot_nodes[i], "");
                node.paint_extra = .{ .image = .{ .texture_id = self.itemTex(id), .width = 32, .height = 32 } };
                node.style.bg_color = .{ .r = 0.09, .g = 0.20, .b = 0.16, .a = 1.0 };
                node.style.hover_bg_color = .{ .r = 0.14, .g = 0.30, .b = 0.23, .a = 1.0 };
                node.style.border_color = c_emerald;
                node.style.hover_border_color = c_emerald_bright;
            } else {
                const num_txt = try std.fmt.bufPrint(&buf, "{d}", .{i + 1});
                try self.tree.setText(self.slot_nodes[i], num_txt);
                node.paint_extra = .none;
                node.style.bg_color = .{ .r = 0.105, .g = 0.128, .b = 0.180, .a = 1.0 };
                node.style.hover_bg_color = .{ .r = 0.15, .g = 0.185, .b = 0.26, .a = 1.0 };
                node.style.border_color = c_surface_border;
                node.style.hover_border_color = c_emerald;
                node.style.text_color = c_text_muted;
            }
        }

        for (0..CONTAINER_SLOTS) |i| {
            const id = self.container_items[i];
            const node = &self.tree.nodes.items[self.container_nodes[i]];
            const icon_node = &self.tree.nodes.items[self.container_icon_nodes[i]];
            if (id != 0) {
                try self.tree.setText(self.container_nodes[i], self.itemName(id));
                icon_node.paint_extra = .{ .image = .{ .texture_id = self.itemTex(id), .width = 24, .height = 24 } };
                node.style.bg_color = .{ .r = 0.12, .g = 0.24, .b = 0.19, .a = 1.0 };
                node.style.hover_bg_color = .{ .r = 0.16, .g = 0.32, .b = 0.25, .a = 1.0 };
                node.style.border_color = c_emerald;
                node.style.hover_border_color = c_emerald_bright;
                node.style.text_color = c_text_primary;
            } else {
                const box_txt = try std.fmt.bufPrint(&buf, "Bag {d}", .{i + 1});
                try self.tree.setText(self.container_nodes[i], box_txt);
                icon_node.paint_extra = .{ .image = .{
                    .texture_id = if (i == 0) self.icons.bag_accent else self.icons.bag_gold,
                    .width = 22,
                    .height = 22,
                } };
                node.style.bg_color = .{ .r = 0.13, .g = 0.115, .b = 0.105, .a = 1.0 };
                node.style.hover_bg_color = .{ .r = 0.19, .g = 0.165, .b = 0.145, .a = 1.0 };
                node.style.border_color = .{ .r = 0.36, .g = 0.29, .b = 0.22, .a = 0.90 };
                node.style.hover_border_color = .{ .r = 0.88, .g = 0.68, .b = 0.36, .a = 1.0 };
                node.style.text_color = c_text_muted;
            }
        }

        const win = ui_core.binding.VirtualGridWindow.compute(CATALOG_TOTAL_ITEMS, 1, 46.0, self.catalog_scroll_y, 276.0, 0);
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
                const item_id: u64 = (item_idx % ITEM_KIND_COUNT) + 1;
                self.tree.nodes.items[self.catalog_row_icon_nodes[r]].paint_extra = .{
                    .image = .{ .texture_id = self.itemTex(item_id), .width = 28, .height = 28 },
                };
                const row_txt = try std.fmt.bufPrint(&buf, "Catalog Item #{d} ({s})", .{ item_idx + 1, self.itemName(item_id) });
                try self.tree.setText(self.catalog_row_label_nodes[r], row_txt);
                const price_txt = try std.fmt.bufPrint(&buf, "{d} CR", .{cost});
                try self.tree.setText(self.catalog_row_price_nodes[r], price_txt);
                self.tree.nodes.items[self.catalog_row_nodes[r]].user_tag = @intCast(cost);
            }
        }

        const msg_key = if ((self.message_page % 2) == 0) "msg.welcome" else "msg.hint";
        var lines: std.ArrayList([]const u8) = .empty;
        defer lines.deinit(self.allocator);
        try self.tree.wrapText(self.allocator, self.loc.lookup(msg_key), 650.0, 1.55, &lines);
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
        self.tree.setVisibility(self.modal_backdrop_idx, self.modal_open);
        if (self.modal_open) {
            const prev_focus = if (self.tree.focused_node) |fi| self.tree.idOf(fi) else null;
            try self.focus_stack.pushModal(self.allocator, self.tree.idOf(self.modal_root_idx).?, prev_focus);
            self.tree.setVisibility(self.modal_root_idx, true);
            self.tree.setFocus(self.modal_resume_idx, false);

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
                .from_color = .{ .r = 0.075, .g = 0.098, .b = 0.142, .a = 0.0 },
                .to_color = .{ .r = 0.075, .g = 0.098, .b = 0.142, .a = 0.98 },
            });
        } else {
            self.tree.setVisibility(self.modal_root_idx, false);
            var restored_idx: ?usize = null;
            if (self.focus_stack.popModal()) |prev_id| {
                restored_idx = self.tree.resolveId(prev_id);
            }
            self.tree.setFocus(restored_idx, false);
        }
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
        _ = st.toasts.push(if (st.compact_locale) "Preset: Compact" else "Preset: Full", 2.2, 0) catch {};
        st.refreshAllTexts() catch {};
    } else if (std.mem.eql(u8, ev.payload, "hud.add_item")) {
        st.addSampleItem() catch {};
        _ = st.toasts.push("Added item to inventory", 2.0, 1) catch {};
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
                st.addSampleItem() catch {};
                st.refreshAllTexts() catch {};
            }
        }
    }
}

fn uiUpdateSystem(ctx: *engine.SystemContext) !void {
    const st = ctx.resources.get(UiShowcaseState) orelse return;
    const dt: f32 = @floatCast(ctx.dt);

    if (st.input.wasKeyPressed(58)) { // F1
        st.show_inspector = !st.show_inspector;
        _ = st.toasts.push(if (st.show_inspector) "UI Inspector: ON (F1)" else "UI Inspector: OFF (F1)", 2.0, 0) catch {};
    }
    if (st.input.wasKeyPressed(41)) { // Esc
        try st.toggleModal();
    }
    if (!ui_core.focus.inputConsumed(st.tree)) {
        if (st.input.wasKeyPressed(15)) { // L
            st.compact_locale = !st.compact_locale;
            try st.loc.setLocale(if (st.compact_locale) "en-compact" else "en");
            try st.refreshAllTexts();
        }
        if (st.input.wasKeyPressed(12)) { // I
            try st.addSampleItem();
        }
    }

    if (st.input.last_text_len > 0) {
        _ = try st.tree.handleTextInput(st.input.last_text[0..st.input.last_text_len]);
    }
    if (st.input.wasKeyPressed(42)) { // Backspace
        _ = try st.tree.handleBackspace();
    }

    if (!ui_core.focus.inputConsumed(st.tree) and st.input.scroll_y != 0.0) {
        st.catalog_scroll_y = std.math.clamp(st.catalog_scroll_y - st.input.scroll_y * 46.0, 0.0, 46.0 * @as(f32, @floatFromInt(CATALOG_TOTAL_ITEMS - CATALOG_VISIBLE_ROWS)));
        try st.refreshAllTexts();
    }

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
            st.tree.setFocus(next_idx, true);
            st.tree.markPaintDirty();
        }
    }

    const px = window_sdl3.pixelSize(st.app);
    const dpi: f32 = if (px) |p| (if (p.dpi_scale > 0.0) p.dpi_scale else 1.0) else 1.0;
    const log_w: f32 = if (px) |p| @as(f32, @floatFromInt(p.width)) / dpi else 1280.0;
    const log_h: f32 = if (px) |p| @as(f32, @floatFromInt(p.height)) / dpi else 720.0;

    const backdrop = &st.tree.nodes.items[st.modal_backdrop_idx];
    backdrop.style.width_spec = .{ .px = log_w };
    backdrop.style.height_spec = .{ .px = log_h };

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

    st.tree.setVisibility(st.drag_badge_idx, st.drag_drop.active);
    if (st.drag_drop.active) {
        const badge = &st.tree.nodes.items[st.drag_badge_idx];
        const new_left = st.drag_drop.pointer_x + 12.0;
        const new_top = st.drag_drop.pointer_y + 12.0;
        if (badge.style.left != new_left or badge.style.top != new_top) {
            badge.style.left = new_left;
            badge.style.top = new_top;
            st.tree.markLayoutDirty();
        }
        st.tree.nodes.items[st.drag_badge_icon_idx].paint_extra = .{
            .image = .{ .texture_id = st.itemTex(st.drag_drop.payload.item_id), .width = 24, .height = 24 },
        };
        try st.tree.setText(st.drag_badge_idx, st.itemName(st.drag_drop.payload.item_id));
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
    const tip_visible = st.tooltip.visible and !st.drag_drop.active and !st.modal_open;
    st.tree.setVisibility(st.tooltip_idx, tip_visible);
    if (tip_visible) {
        const tip_node = &st.tree.nodes.items[st.tooltip_idx];
        if (tip_node.style.left != st.tooltip.x or tip_node.style.top != st.tooltip.y) {
            tip_node.style.left = st.tooltip.x;
            tip_node.style.top = st.tooltip.y;
            st.tree.markLayoutDirty();
        }
        try st.tree.setText(st.tooltip_idx, UiShowcaseState.itemFullTitle(tip_item));
    }

    if (st.modal_open and !st.transitions.reduced_motion) {
        st.wheel_hue = @mod(st.wheel_hue + dt * 45.0, 360.0);
        st.tree.nodes.items[st.modal_wheel_idx].paint_extra = .{
            .color_wheel = .{ .hue_deg = st.wheel_hue, .ring_width = 10.0 },
        };
        st.tree.markPaintDirty();
    }

    st.toasts.step(dt);
    if (st.toasts.items.items.len > 0) {
        const latest = st.toasts.items.items[st.toasts.items.items.len - 1];
        st.tree.setVisibility(st.toast_banner_idx, true);
        const new_op = std.math.clamp(latest.remaining_s * 1.5, 0.0, 1.0);
        const toast_node = &st.tree.nodes.items[st.toast_banner_idx];
        if (toast_node.style.opacity != new_op) {
            toast_node.style.opacity = new_op;
            st.tree.markPaintDirty();
        }
        try st.tree.setText(st.toast_banner_idx, latest.message);
    } else {
        st.tree.setVisibility(st.toast_banner_idx, false);
    }

    st.transitions.step(st.tree, dt);
    st.tree.setViewport(log_w, log_h, dpi);
    st.tree.layoutIfDirty(log_w, log_h);
}

fn uiRenderSystem(ctx: *engine.SystemContext) !void {
    const st = ctx.resources.get(UiShowcaseState) orelse return;
    const frame_alloc = st.frame_arena.allocator();
    defer _ = st.frame_arena.reset(.retain_capacity);

    var cmds: std.ArrayList(graphics.DrawCommand) = .empty;
    try cmds.append(frame_alloc, .{ .clear = c_canvas });
    try st.tree.paint(frame_alloc, &cmds);
    if (st.show_inspector) {
        try st.tree.paintInspector(frame_alloc, &cmds);
    }
    st.tree.clearDirtyFlags();

    try st.gfx.beginFrame(st.rt);
    try st.gfx.submitDrawCommands(st.rt, cmds.items);
    _ = try st.gfx.present(st.rt);
}

fn addSidebarRow(tree: *ui_core.UiTree, parent: usize, id: []const u8, label: []const u8, icon_kind: graphics.IconKind, active: bool) !void {
    const row = try tree.createNode(parent, .{
        .id = id,
        .kind = .button,
        .focusable = true,
        .style = .{
            .direction = .row,
            .align_items = .center,
            .gap = 10,
            .height_spec = .{ .px = 34 },
            .min_height = 34,
            .padding_edges = ui_core.Edges.xy(10, 6),
            .bg_color = if (active) .{ .r = 0.11, .g = 0.25, .b = 0.19, .a = 1.0 } else c_clear,
            .hover_bg_color = .{ .r = 0.12, .g = 0.17, .b = 0.24, .a = 1.0 },
            .border_color = if (active) c_emerald else c_clear,
            .hover_border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 8, 8, 8, 8 },
        },
    });
    _ = try tree.createNode(row, .{
        .id = "sb_ic",
        .kind = .panel,
        .pickable = false,
        .paint_extra = .{ .icon = .{ .kind = icon_kind, .size = 16, .color = if (active) c_emerald_bright else c_text_muted } },
        .style = .{ .width_spec = .{ .px = 18 }, .height_spec = .{ .px = 18 }, .min_height = 18, .padding = 0, .bg_color = c_clear },
    });
    _ = try tree.createNode(row, .{
        .id = "sb_lbl",
        .kind = .label,
        .text = label,
        .pickable = false,
        .style = .{ .height_spec = .{ .px = 22 }, .min_height = 22, .padding = 0, .bg_color = c_clear, .font_scale = 1.5, .text_color = if (active) c_text_primary else c_text_muted },
    });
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

    var icons = IconTextures{};
    icons.items[0] = try uploadEmbeddedPng(&app, allocator, "assets/items/apple_64.png");
    icons.items[1] = try uploadEmbeddedPng(&app, allocator, "assets/items/wood_bundle_64.png");
    icons.items[2] = try uploadEmbeddedPng(&app, allocator, "assets/items/stone_64.png");
    icons.items[3] = try uploadEmbeddedPng(&app, allocator, "assets/items/metal_ingot_64.png");
    icons.items[4] = try uploadEmbeddedPng(&app, allocator, "assets/items/leaf_64.png");
    icons.items[5] = try uploadEmbeddedPng(&app, allocator, "assets/items/purple_crystal_64.png");
    icons.items[6] = try uploadEmbeddedPng(&app, allocator, "assets/items/blue_potion_64.png");
    icons.items[7] = try uploadEmbeddedPng(&app, allocator, "assets/items/torch_64.png");
    icons.items[8] = try uploadEmbeddedPng(&app, allocator, "assets/items/medkit_64.png");
    icons.items[9] = try uploadEmbeddedPng(&app, allocator, "assets/items/battery_64.png");
    icons.items[10] = try uploadEmbeddedPng(&app, allocator, "assets/items/keycard_64.png");
    icons.bag_accent = try uploadEmbeddedPng(&app, allocator, "assets/ui/bag_accent_64.png");
    icons.bag_gold = try uploadEmbeddedPng(&app, allocator, "assets/ui/bag_gold_64.png");
    icons.bag_neutral = try uploadEmbeddedPng(&app, allocator, "assets/ui/bag_neutral_64.png");
    icons.credits = try uploadEmbeddedPng(&app, allocator, "assets/items/credits_64.png");
    icons.lightbulb = try uploadEmbeddedPng(&app, allocator, "assets/ui/lightbulb_accent_64.png");

    var loc = try ui_core.localization.LocalizationTable.init(allocator, "en", "en");
    var loc_transferred = false;
    defer if (!loc_transferred) loc.deinit();
    try loc.put("en", "hud.credits", "Credits");
    try loc.put("en-compact", "hud.credits", "CR");
    try loc.put("en", "catalog.title", "Virtual Catalog");
    try loc.put("en-compact", "catalog.title", "Catalog");
    try loc.put("en", "msg.welcome", "Drag items between the 8x5 Inventory Grid and Bag zones, click catalog rows to purchase, scroll the 10k virtual list, or press Esc for Settings.");
    try loc.put("en-compact", "msg.welcome", "Drag Grid -> Bag | Scroll 10k catalog | Esc: modal overlay.");
    try loc.put("en", "msg.hint", "Use arrow keys for directional focus navigation, hover slots for tooltips, press I to add an item, and L to toggle presets.");
    try loc.put("en-compact", "msg.hint", "Arrows: focus | Hover: tooltip | I: add | L: preset.");

    // 1. Left Navigation Sidebar
    const sidebar = try tree.createNode(null, .{
        .id = "sidebar",
        .kind = .panel,
        .style = .{
            .position = .absolute,
            .left = 0,
            .top = 0,
            .width_spec = .{ .px = 200 },
            .height_spec = .{ .px = 720 },
            .padding = 14,
            .gap = 6,
            .bg_color = c_sidebar,
            .border_color = c_surface_border,
            .border_widths = .{ 0, 1, 0, 0 },
        },
    });
    const brand_row = try tree.createNode(sidebar, .{
        .id = "brand",
        .kind = .panel,
        .style = .{ .direction = .row, .align_items = .center, .gap = 10, .height_spec = .{ .px = 42 }, .min_height = 42, .padding = 4, .bg_color = c_clear },
    });
    _ = try tree.createNode(brand_row, .{
        .id = "brand_ic",
        .kind = .panel,
        .paint_extra = .{ .icon = .{ .kind = .grid_2x2, .size = 22, .color = c_emerald_bright } },
        .style = .{ .width_spec = .{ .px = 26 }, .height_spec = .{ .px = 26 }, .min_height = 26, .padding = 0, .bg_color = c_clear },
    });
    _ = try tree.createNode(brand_row, .{
        .id = "brand_title",
        .kind = .label,
        .text = "Zengy UI",
        .style = .{ .height_spec = .{ .px = 26 }, .min_height = 26, .padding = 0, .bg_color = c_clear, .font_scale = 2.0, .text_color = c_text_primary },
    });
    try addSidebarRow(tree, sidebar, "sb_items", "Items", .grid_2x2, true);
    try addSidebarRow(tree, sidebar, "sb_cats", "Categories", .list_bullet, false);
    try addSidebarRow(tree, sidebar, "sb_tags", "Tags", .sliders_horizontal, false);
    try addSidebarRow(tree, sidebar, "sb_recipes", "Recipes", .file, false);
    try addSidebarRow(tree, sidebar, "sb_rules", "Rules", .settings, false);
    _ = try tree.createNode(sidebar, .{
        .id = "sb_col_hdr",
        .kind = .label,
        .text = "Collections",
        .style = .{ .min_height = 24, .padding_edges = ui_core.Edges.xy(8, 6), .bg_color = c_clear, .font_scale = 1.4, .text_color = c_text_muted },
    });
    try addSidebarRow(tree, sidebar, "col_tools", "Tools", .folder, false);
    try addSidebarRow(tree, sidebar, "col_res", "Resources", .folder, false);
    try addSidebarRow(tree, sidebar, "col_cons", "Consumables", .folder, false);

    // 2. Top Tab Header
    const top_tabs = try tree.createNode(null, .{
        .id = "top_tabs",
        .kind = .panel,
        .style = .{
            .position = .absolute,
            .left = 216,
            .top = 12,
            .direction = .row,
            .align_items = .center,
            .gap = 10,
            .width_spec = .{ .px = 620 },
            .height_spec = .{ .px = 42 },
            .min_height = 42,
            .padding = 4,
            .bg_color = c_surface,
            .border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 10, 10, 10, 10 },
        },
    });
    _ = try tree.createNode(top_tabs, .{
        .id = "tab_inv",
        .kind = .button,
        .text = "Inventory",
        .focusable = true,
        .style = .{
            .width_spec = .{ .px = 136 },
            .height_spec = .{ .px = 32 },
            .min_height = 32,
            .text_align = .center,
            .font_scale = 1.55,
            .bg_color = .{ .r = 0.12, .g = 0.30, .b = 0.22, .a = 1.0 },
            .hover_bg_color = .{ .r = 0.16, .g = 0.40, .b = 0.29, .a = 1.0 },
            .border_color = c_emerald,
            .hover_border_color = c_emerald_bright,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 7, 7, 7, 7 },
        },
    });
    _ = try tree.createNode(top_tabs, .{
        .id = "tab_cat",
        .kind = .button,
        .text = "Catalog",
        .focusable = true,
        .style = .{
            .width_spec = .{ .px = 130 },
            .height_spec = .{ .px = 32 },
            .min_height = 32,
            .text_align = .center,
            .font_scale = 1.55,
            .bg_color = c_clear,
            .hover_bg_color = .{ .r = 0.12, .g = 0.16, .b = 0.23, .a = 1.0 },
            .corner_radii = .{ 7, 7, 7, 7 },
        },
    });
    const top_preset_btn_idx = try tree.createNode(top_tabs, .{
        .id = "hud_lang",
        .kind = .button,
        .action = "hud.toggle_lang",
        .focusable = true,
        .style = .{
            .width_spec = .{ .px = 175 },
            .height_spec = .{ .px = 32 },
            .min_height = 32,
            .text_align = .center,
            .font_scale = 1.5,
            .bg_color = c_clear,
            .hover_bg_color = .{ .r = 0.12, .g = 0.16, .b = 0.23, .a = 1.0 },
            .corner_radii = .{ 7, 7, 7, 7 },
        },
    });
    _ = try tree.createNode(top_tabs, .{
        .id = "hud_pause",
        .kind = .button,
        .text = "Settings (Esc)",
        .action = "hud.pause",
        .focusable = true,
        .style = .{
            .width_spec = .{ .px = 148 },
            .height_spec = .{ .px = 32 },
            .min_height = 32,
            .text_align = .center,
            .font_scale = 1.5,
            .bg_color = .{ .r = 0.22, .g = 0.16, .b = 0.34, .a = 1.0 },
            .hover_bg_color = .{ .r = 0.32, .g = 0.23, .b = 0.48, .a = 1.0 },
            .border_color = .{ .r = 0.44, .g = 0.32, .b = 0.62, .a = 0.85 },
            .hover_border_color = .{ .r = 0.68, .g = 0.52, .b = 0.92, .a = 1.0 },
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 7, 7, 7, 7 },
        },
    });

    // 3. Status & Action Toolbar
    const toolbar = try tree.createNode(null, .{
        .id = "toolbar",
        .kind = .panel,
        .style = .{
            .position = .absolute,
            .left = 216,
            .top = 64,
            .direction = .row,
            .align_items = .center,
            .gap = 12,
            .padding_edges = ui_core.Edges.xy(14, 6),
            .width_spec = .{ .px = 1048 },
            .height_spec = .{ .px = 46 },
            .min_height = 46,
            .bg_color = c_surface,
            .border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 10, 10, 10, 10 },
        },
    });
    _ = try tree.createNode(toolbar, .{
        .id = "cr_icon",
        .kind = .panel,
        .paint_extra = .{ .image = .{ .texture_id = icons.credits, .width = 24, .height = 24 } },
        .style = .{ .width_spec = .{ .px = 26 }, .height_spec = .{ .px = 26 }, .min_height = 26, .padding = 0, .bg_color = c_clear },
    });
    const hud_status_idx = try tree.createNode(toolbar, .{
        .id = "hud_status",
        .kind = .label,
        .style = .{ .width_spec = .{ .px = 148 }, .height_spec = .{ .px = 28 }, .min_height = 28, .padding = 0, .bg_color = c_clear, .font_scale = 1.75, .text_color = c_text_primary },
    });
    const stamina_label_idx = try tree.createNode(toolbar, .{
        .id = "sta_label",
        .kind = .label,
        .style = .{ .width_spec = .{ .px = 82 }, .height_spec = .{ .px = 28 }, .min_height = 28, .padding = 0, .bg_color = c_clear, .font_scale = 1.55, .text_align = .right, .text_color = c_text_muted },
    });
    const stamina_track = try tree.createNode(toolbar, .{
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
            .stops = .{ c_emerald, c_emerald_bright, c_emerald_bright, c_emerald },
        } },
        .style = .{ .width_spec = .{ .px = STAMINA_TRACK_INNER_W }, .height_spec = .{ .px = 10 }, .min_height = 10, .padding = 0, .bg_color = c_clear, .corner_radii = .{ 5, 5, 5, 5 } },
    });
    _ = try tree.createNode(toolbar, .{
        .id = "btn_add_item",
        .kind = .button,
        .text = "+ Add Item (I)",
        .action = "hud.add_item",
        .focusable = true,
        .style = .{
            .width_spec = .{ .px = 158 },
            .height_spec = .{ .px = 32 },
            .min_height = 32,
            .text_align = .center,
            .font_scale = 1.5,
            .bg_color = .{ .r = 0.13, .g = 0.34, .b = 0.24, .a = 1.0 },
            .hover_bg_color = .{ .r = 0.18, .g = 0.46, .b = 0.33, .a = 1.0 },
            .pressed_bg_color = .{ .r = 0.09, .g = 0.25, .b = 0.17, .a = 1.0 },
            .pressed_offset_y = 1.5,
            .border_color = c_emerald,
            .hover_border_color = c_emerald_bright,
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
        tree.nodes.items[mb].style.top = 70;
        tree.nodes.items[mb].style.width_spec = .{ .px = 414 };
        tree.nodes.items[mb].style.height_spec = .{ .px = 34 };
        tree.nodes.items[mb].style.min_height = 34;
        tree.nodes.items[mb].style.padding = 0;
        tree.nodes.items[mb].style.bg_color = c_clear;
    }
    if (tree.findById("search_input")) |si| {
        const s_node = &tree.nodes.items[si];
        s_node.style.height_spec = .{ .px = 34 };
        s_node.style.min_height = 34;
        s_node.style.padding_edges = ui_core.Edges.xy(12, 7);
        s_node.style.font_scale = 1.5;
        s_node.style.bg_color = c_surface_inset;
        s_node.style.hover_bg_color = .{ .r = 0.07, .g = 0.09, .b = 0.14, .a = 1.0 };
        s_node.style.border_color = c_surface_border;
        s_node.style.hover_border_color = c_emerald;
        s_node.style.border_widths = .{ 1, 1, 1, 1 };
        s_node.style.corner_radii = .{ 8, 8, 8, 8 };
    }

    // 4. Left Workspace Card: Inventory (8x5 Grid) & Quick Bags
    const inv_panel = try tree.createNode(null, .{
        .id = "inv_panel",
        .kind = .panel,
        .style = .{
            .position = .absolute,
            .left = 216,
            .top = 122,
            .width_spec = .{ .px = 568 },
            .height_spec = .{ .px = 416 },
            .padding = 14,
            .gap = 8,
            .bg_color = c_surface,
            .border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 12, 12, 12, 12 },
            .shadow = .{ .offset_x = 0, .offset_y = 6, .spread = 2, .color = .{ .r = 0, .g = 0, .b = 0, .a = 0.40 } },
        },
    });
    _ = try tree.createNode(inv_panel, .{
        .id = "inv_title",
        .kind = .label,
        .text = "Inventory (8x5 Grid)  -  Click & Drag Icons",
        .style = .{ .min_height = 22, .padding = 0, .bg_color = c_clear, .font_scale = 1.75, .text_color = c_text_primary },
    });
    const inv_grid = try tree.createNode(inv_panel, .{
        .id = "inv_grid",
        .kind = .panel,
        .style = .{
            .layout_mode = .grid,
            .grid = .{ .columns = 8, .column_gap = 5, .row_gap = 5, .cell_width = 63, .cell_height = 49 },
            .width_spec = .{ .px = 540 },
            .height_spec = .{ .px = 268 },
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
                .min_height = 49,
                .font_scale = 1.4,
                .text_align = .center,
                .border_widths = .{ 1, 1, 1, 1 },
                .corner_radii = .{ 7, 7, 7, 7 },
            },
        });
    }
    _ = try tree.createNode(inv_panel, .{
        .id = "container_title",
        .kind = .label,
        .text = "Quick Containers / Swap Zones",
        .style = .{ .min_height = 18, .padding = 0, .bg_color = c_clear, .font_scale = 1.4, .text_color = c_text_muted },
    });
    const container_row = try tree.createNode(inv_panel, .{
        .id = "container_row",
        .kind = .panel,
        .style = .{ .direction = .row, .gap = 8, .width_spec = .{ .px = 540 }, .height_spec = .{ .px = 46 }, .padding = 0, .bg_color = c_clear },
    });
    var container_nodes: [CONTAINER_SLOTS]usize = undefined;
    var container_icon_nodes: [CONTAINER_SLOTS]usize = undefined;
    for (0..CONTAINER_SLOTS) |i| {
        var name_buf: [24]u8 = undefined;
        const name = try std.fmt.bufPrint(&name_buf, "box_{d}", .{i});
        container_nodes[i] = try tree.createNode(container_row, .{
            .id = name,
            .kind = .button,
            .focusable = true,
            .style = .{
                .direction = .row,
                .align_items = .center,
                .gap = 6,
                .padding_edges = ui_core.Edges.xy(10, 4),
                .width_spec = .{ .px = 129 },
                .height_spec = .{ .px = 44 },
                .min_height = 44,
                .font_scale = 1.45,
                .text_align = .center,
                .border_widths = .{ 1, 1, 1, 1 },
                .corner_radii = .{ 8, 8, 8, 8 },
            },
        });
        container_icon_nodes[i] = try tree.createNode(container_nodes[i], .{
            .id = "box_ic",
            .kind = .panel,
            .pickable = false,
            .style = .{ .width_spec = .{ .px = 24 }, .height_spec = .{ .px = 24 }, .min_height = 24, .padding = 0, .bg_color = c_clear },
        });
    }

    // 5. Right Workspace Card: Virtualized Catalog (10,000 Logical Items)
    const catalog_panel = try tree.createNode(null, .{
        .id = "catalog_panel",
        .kind = .panel,
        .style = .{
            .position = .absolute,
            .left = 798,
            .top = 122,
            .width_spec = .{ .px = 466 },
            .height_spec = .{ .px = 416 },
            .padding = 14,
            .gap = 8,
            .bg_color = c_surface,
            .border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 12, 12, 12, 12 },
            .shadow = .{ .offset_x = 0, .offset_y = 6, .spread = 2, .color = .{ .r = 0, .g = 0, .b = 0, .a = 0.40 } },
        },
    });
    const catalog_title_idx = try tree.createNode(catalog_panel, .{
        .id = "catalog_title",
        .kind = .label,
        .style = .{ .min_height = 26, .padding = 0, .bg_color = c_clear, .font_scale = 1.75, .text_color = c_text_primary },
    });
    var catalog_row_nodes: [CATALOG_VISIBLE_ROWS]usize = undefined;
    var catalog_row_icon_nodes: [CATALOG_VISIBLE_ROWS]usize = undefined;
    var catalog_row_label_nodes: [CATALOG_VISIBLE_ROWS]usize = undefined;
    var catalog_row_price_nodes: [CATALOG_VISIBLE_ROWS]usize = undefined;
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
                .direction = .row,
                .align_items = .center,
                .gap = 10,
                .padding_edges = ui_core.Edges.xy(10, 4),
                .min_height = 46,
                .height_spec = .{ .px = 46 },
                .bg_color = .{ .r = 0.105, .g = 0.135, .b = 0.195, .a = 1.0 },
                .hover_bg_color = .{ .r = 0.15, .g = 0.21, .b = 0.30, .a = 1.0 },
                .border_color = c_surface_border,
                .hover_border_color = c_emerald,
                .border_widths = .{ 1, 1, 1, 1 },
                .corner_radii = .{ 8, 8, 8, 8 },
            },
        });
        catalog_row_icon_nodes[r] = try tree.createNode(catalog_row_nodes[r], .{
            .id = "cat_ic",
            .kind = .panel,
            .pickable = false,
            .style = .{ .width_spec = .{ .px = 30 }, .height_spec = .{ .px = 30 }, .min_height = 30, .padding = 0, .bg_color = c_clear },
        });
        catalog_row_label_nodes[r] = try tree.createNode(catalog_row_nodes[r], .{
            .id = "cat_lbl",
            .kind = .label,
            .pickable = false,
            .style = .{ .width_spec = .{ .px = 260 }, .height_spec = .{ .px = 24 }, .min_height = 24, .padding = 0, .bg_color = c_clear, .font_scale = 1.45, .text_color = c_text_primary, .text_overflow = .ellipsis },
        });
        _ = try tree.createNode(catalog_row_nodes[r], .{
            .id = "cat_cr_ic",
            .kind = .panel,
            .pickable = false,
            .paint_extra = .{ .image = .{ .texture_id = icons.credits, .width = 18, .height = 18 } },
            .style = .{ .width_spec = .{ .px = 20 }, .height_spec = .{ .px = 20 }, .min_height = 20, .padding = 0, .bg_color = c_clear },
        });
        catalog_row_price_nodes[r] = try tree.createNode(catalog_row_nodes[r], .{
            .id = "cat_price",
            .kind = .label,
            .pickable = false,
            .style = .{ .width_spec = .{ .px = 78 }, .height_spec = .{ .px = 24 }, .min_height = 24, .padding = 0, .bg_color = c_clear, .font_scale = 1.45, .text_align = .right, .text_color = c_emerald_bright },
        });
    }

    // 6. Bottom Interactive System Tips Banner
    const msg_panel = try tree.createNode(null, .{
        .id = "msg_panel",
        .kind = .panel,
        .style = .{
            .position = .absolute,
            .left = 216,
            .top = 552,
            .direction = .row,
            .align_items = .center,
            .gap = 14,
            .width_spec = .{ .px = 1048 },
            .height_spec = .{ .px = 152 },
            .padding = 14,
            .bg_color = c_surface,
            .border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 12, 12, 12, 12 },
            .shadow = .{ .offset_x = 0, .offset_y = 6, .spread = 2, .color = .{ .r = 0, .g = 0, .b = 0, .a = 0.40 } },
        },
    });
    const tip_badge = try tree.createNode(msg_panel, .{
        .id = "tip_badge",
        .kind = .panel,
        .style = .{
            .width_spec = .{ .px = 52 },
            .height_spec = .{ .px = 52 },
            .min_height = 52,
            .padding = 10,
            .bg_color = .{ .r = 0.10, .g = 0.24, .b = 0.18, .a = 1.0 },
            .border_color = c_emerald,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 26, 26, 26, 26 },
        },
    });
    _ = try tree.createNode(tip_badge, .{
        .id = "tip_ic",
        .kind = .panel,
        .paint_extra = .{ .image = .{ .texture_id = icons.lightbulb, .width = 28, .height = 28 } },
        .style = .{ .width_spec = .{ .px = 30 }, .height_spec = .{ .px = 30 }, .min_height = 30, .padding = 0, .bg_color = c_clear },
    });
    const msg_body = try tree.createNode(msg_panel, .{
        .id = "msg_body",
        .kind = .panel,
        .style = .{ .width_spec = .{ .px = 735 }, .height_spec = .{ .px = 122 }, .padding = 0, .gap = 6, .bg_color = c_clear },
    });
    _ = try tree.createNode(msg_body, .{
        .id = "msg_hdr_lbl",
        .kind = .label,
        .text = "Interactive [color=#57EB9C]System Tips[/color]  (F1: Inspector)",
        .rich_text = true,
        .style = .{ .height_spec = .{ .px = 24 }, .min_height = 24, .padding = 0, .bg_color = c_clear, .font_scale = 1.7, .text_color = c_text_primary, .text_shadow = .{ .offset_x = 1, .offset_y = 1 } },
    });
    const message_text_idx = try tree.createNode(msg_body, .{
        .id = "msg_text",
        .kind = .label,
        .style = .{
            .min_height = 84,
            .padding = 10,
            .font_scale = 1.55,
            .bg_color = c_surface_inset,
            .border_color = c_surface_border,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 8, 8, 8, 8 },
        },
    });
    _ = try tree.createNode(msg_panel, .{
        .id = "msg_next",
        .kind = .button,
        .text = "Next Message",
        .action = "msg.next",
        .focusable = true,
        .style = .{
            .width_spec = .{ .px = 195 },
            .height_spec = .{ .px = 42 },
            .min_height = 42,
            .text_align = .center,
            .font_scale = 1.55,
            .bg_color = .{ .r = 0.13, .g = 0.34, .b = 0.24, .a = 1.0 },
            .hover_bg_color = .{ .r = 0.18, .g = 0.48, .b = 0.34, .a = 1.0 },
            .border_color = c_emerald,
            .hover_border_color = c_emerald_bright,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 8, 8, 8, 8 },
        },
    });

    // 7. Fullscreen Dimmed Backdrop Scrim + Pause Modal (`UiLayer.modal`)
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
            .bg_color = c_surface,
            .border_color = c_emerald,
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
        .paint_extra = .{ .icon = .{ .kind = .settings, .size = 20, .color = c_emerald_bright } },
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
            .font_scale = 1.65,
            .bg_color = .{ .r = 0.13, .g = 0.34, .b = 0.24, .a = 1.0 },
            .hover_bg_color = .{ .r = 0.18, .g = 0.48, .b = 0.34, .a = 1.0 },
            .border_color = c_emerald,
            .hover_border_color = c_emerald_bright,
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
            .font_scale = 1.65,
            .bg_color = .{ .r = 0.16, .g = 0.22, .b = 0.34, .a = 1.0 },
            .hover_bg_color = .{ .r = 0.22, .g = 0.30, .b = 0.46, .a = 1.0 },
            .border_color = c_surface_border,
            .hover_border_color = c_emerald,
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
        .paint_extra = .{ .color_wheel = .{ .hue_deg = 155.0, .ring_width = 10.0 } },
        .style = .{ .width_spec = .{ .px = 80 }, .height_spec = .{ .px = 80 }, .min_height = 80, .padding = 0, .bg_color = c_clear },
    });
    _ = try tree.createNode(modal_wheel_row, .{
        .id = "modal_wheel_lbl",
        .kind = .label,
        .text = "HSL Color Wheel\nLive Overlay",
        .style = .{ .width_spec = .{ .px = 230 }, .height_spec = .{ .px = 46 }, .min_height = 46, .padding = 0, .bg_color = c_clear, .font_scale = 1.5, .text_color = c_text_muted },
    });

    // 8. Floating Tooltip & Drag Ghost Badge (`UiLayer.overlay`)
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
            .font_scale = 1.45,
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
            .direction = .row,
            .align_items = .center,
            .gap = 6,
            .padding_edges = ui_core.Edges.xy(8, 4),
            .width_spec = .{ .px = 148 },
            .height_spec = .{ .px = 36 },
            .min_height = 36,
            .text_align = .center,
            .font_scale = 1.5,
            .bg_color = .{ .r = 0.13, .g = 0.34, .b = 0.24, .a = 0.96 },
            .border_color = c_emerald_bright,
            .border_widths = .{ 1.5, 1.5, 1.5, 1.5 },
            .corner_radii = .{ 8, 8, 8, 8 },
        },
    });
    const drag_badge_icon_idx = try tree.createNode(drag_badge_idx, .{
        .id = "drag_badge_ic",
        .kind = .panel,
        .pickable = false,
        .style = .{ .width_spec = .{ .px = 24 }, .height_spec = .{ .px = 24 }, .min_height = 24, .padding = 0, .bg_color = c_clear },
    });
    const toast_banner_idx = try tree.createNode(null, .{
        .id = "toast_banner",
        .kind = .panel,
        .pickable = false,
        .style = .{
            .position = .absolute,
            .layer = .overlay,
            .anchor = .top_right,
            .top = 12,
            .right = 16,
            .visible = false,
            .width_spec = .{ .px = 260 },
            .height_spec = .{ .px = 38 },
            .min_height = 38,
            .text_align = .center,
            .font_scale = 1.5,
            .bg_color = .{ .r = 0.11, .g = 0.27, .b = 0.20, .a = 0.96 },
            .border_color = c_emerald_bright,
            .border_widths = .{ 1, 1, 1, 1 },
            .corner_radii = .{ 8, 8, 8, 8 },
            .shadow = .{ .offset_x = 0, .offset_y = 4, .spread = 1, .color = .{ .r = 0, .g = 0, .b = 0, .a = 0.45 } },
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
        .frame_arena = std.heap.ArenaAllocator.init(allocator),
        .loc = loc,
        .bindings = ui_core.binding.BindingStore.init(allocator),
        .transitions = ui_core.transitions.TransitionManager.init(allocator),
        .toasts = ui_core.router.ToastQueue.init(allocator),
        .icons = icons,
        .slot_nodes = slot_nodes,
        .container_nodes = container_nodes,
        .container_icon_nodes = container_icon_nodes,
        .catalog_row_nodes = catalog_row_nodes,
        .catalog_row_icon_nodes = catalog_row_icon_nodes,
        .catalog_row_label_nodes = catalog_row_label_nodes,
        .catalog_row_price_nodes = catalog_row_price_nodes,
        .hud_status_idx = hud_status_idx,
        .stamina_label_idx = stamina_label_idx,
        .stamina_fill_idx = stamina_fill_idx,
        .top_preset_btn_idx = top_preset_btn_idx,
        .message_text_idx = message_text_idx,
        .tooltip_idx = tooltip_idx,
        .drag_badge_idx = drag_badge_idx,
        .drag_badge_icon_idx = drag_badge_icon_idx,
        .modal_backdrop_idx = modal_backdrop_idx,
        .modal_root_idx = modal_root_idx,
        .modal_resume_idx = modal_resume_idx,
        .modal_motion_idx = modal_motion_idx,
        .modal_wheel_idx = modal_wheel_idx,
        .catalog_title_idx = catalog_title_idx,
        .toast_banner_idx = toast_banner_idx,
    };
    state.inventory_items[0] = 1; // Apple
    state.inventory_items[1] = 2; // Wood
    state.inventory_items[2] = 3; // Stone
    state.inventory_items[8] = 8; // Torch
    state.inventory_items[12] = 9; // Medkit
    state.inventory_items[18] = 6; // Crystal
    state.inventory_items[21] = 7; // Potion
    state.inventory_items[26] = 11; // Keycard

    try app.resources.insert(UiShowcaseState, state);
    loc_transferred = true;
    const st_ptr = app.resources.get(UiShowcaseState).?;
    defer {
        st_ptr.frame_arena.deinit();
        st_ptr.focus_stack.deinit(allocator);
        st_ptr.bindings.deinit();
        st_ptr.transitions.deinit();
        st_ptr.toasts.deinit();
        st_ptr.loc.deinit();
    }
    try st_ptr.refreshAllTexts();
    _ = try app.events.subscribe(9002, "ui.action", onUiAction, st_ptr);

    try window_sdl3.runVisualLoop(&app);
}
