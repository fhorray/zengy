//! UI Markup Frontend Tests (`packages/ui/markup/tests/ui_frontends_tests.zig`).
//!
//! Validates HTML-like markup parsing into `ui_core.UiTree` IR.

const std = @import("std");
const testing = std.testing;
const ui_core = @import("ui_core");
const ui_markup = @import("ui_markup");

test "HTML-like markup parses into expected UiTree IR" {
    var tree_html = ui_core.UiTree.init(testing.allocator);
    defer tree_html.deinit();

    const html_src =
        \\<ui-document>
        \\  <panel id="developer.console">
        \\    <label id="caption">Developer Console</label>
        \\    <button id="clear_btn" action="debug.clear">Clear</button>
        \\  </panel>
        \\</ui-document>
    ;

    try ui_markup.parseIntoTree(testing.allocator, html_src, &tree_html);

    try testing.expectEqual(@as(usize, 3), tree_html.nodeCount());
    try testing.expectEqual(ui_core.NodeKind.panel, tree_html.nodes.items[0].kind);
    try testing.expectEqualStrings("developer.console", tree_html.nodes.items[0].id);
    try testing.expectEqual(@as(usize, 2), tree_html.nodes.items[0].children.items.len);
    try testing.expectEqual(ui_core.NodeKind.label, tree_html.nodes.items[1].kind);
    try testing.expectEqualStrings("Developer Console", tree_html.nodes.items[1].text);
    try testing.expectEqual(ui_core.NodeKind.button, tree_html.nodes.items[2].kind);
    try testing.expectEqualStrings("debug.clear", tree_html.nodes.items[2].action);
}

test "ui_markup handles self-closing tags, unknown tags, comments, and attribute edge cases" {
    var tree = ui_core.UiTree.init(testing.allocator);
    defer tree.deinit();

    const src =
        \\<!-- comment with > and < inside -->
        \\<panel id='root' direction="row">
        \\  <unknown-wrapper attr="val">
        \\    <label disabled id="lbl" text="a > \"b\"" />
        \\  </unknown-wrapper>
        \\  <button focusable="true" action='go' />
        \\</panel>
    ;

    try ui_markup.parseIntoTree(testing.allocator, src, &tree);

    try testing.expectEqual(@as(usize, 3), tree.nodeCount());
    try testing.expectEqualStrings("root", tree.nodes.items[0].id);
    try testing.expectEqual(ui_core.FlexDirection.row, tree.nodes.items[0].style.direction);
    try testing.expectEqualStrings("lbl", tree.nodes.items[1].id);
    try testing.expectEqualStrings("a > \\\"b\\\"", tree.nodes.items[1].text);
    try testing.expectEqualStrings("go", tree.nodes.items[2].action);
    try testing.expect(tree.nodes.items[2].focusable);
}

test "ui_markup rejects unclosed and mismatched tags" {
    var tree1 = ui_core.UiTree.init(testing.allocator);
    defer tree1.deinit();
    try testing.expectError(error.UnclosedTag, ui_markup.parseIntoTree(testing.allocator, "<panel id=\"a\">", &tree1));

    var tree2 = ui_core.UiTree.init(testing.allocator);
    defer tree2.deinit();
    try testing.expectError(error.MismatchedClosingTag, ui_markup.parseIntoTree(testing.allocator, "<panel></label>", &tree2));
}

test "ui_markup parseIntoRuntime supports font_id, material_id, is_portal, behavior, events, and template" {
    var rt = ui_core.runtime.UiRuntime.init(testing.allocator);
    defer rt.deinit();

    var reg = ui_core.template.ComponentRegistry.init(testing.allocator);
    defer reg.deinit(null);

    var mount_calls: usize = 0;
    const card_tmpl = ui_core.template.ComponentTemplate{
        .name = "hud_card",
        .root = .{
            .scoped_id = "card_root",
            .kind = .panel,
            .children = &.{
                .{ .scoped_id = "title", .kind = .label, .text = "Card Title" },
            },
        },
        .on_mount = struct {
            fn call(ctx: ?*anyopaque, _: *ui_core.template.ComponentInstance, _: *ui_core.UiTree, _: []const ui_core.template.PropEntry) anyerror!void {
                const counter: *usize = @ptrCast(@alignCast(ctx.?));
                counter.* += 1;
            }
        }.call,
        .hook_ctx = &mount_calls,
    };

    const HookState = struct {
        behavior_updates: usize = 0,
        click_calls: usize = 0,
        attached_behaviors: usize = 0,
        attached_events: usize = 0,

        const BehaviorData = struct {
            updates: *usize,
            fn onUpdate(self: *@This(), _: *ui_core.UiTree, _: ui_core.UiNodeId, _: f32) void {
                self.updates.* += 1;
            }
            const desc = ui_core.behavior.BehaviorDescriptor(@This()){
                .update = onUpdate,
            };
        };

        fn onBehavior(
            ctx: ?*anyopaque,
            runtime_ptr: *ui_core.runtime.UiRuntime,
            node_id: ui_core.UiNodeId,
            behavior_name: []const u8,
            _: []const u8,
        ) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            if (std.mem.eql(u8, behavior_name, "pulse")) {
                _ = try runtime_ptr.behaviors.attach(BehaviorData, node_id, BehaviorData.desc, BehaviorData{
                    .updates = &self.behavior_updates,
                });
                self.attached_behaviors += 1;
            }
        }

        fn onClick(raw: ?*anyopaque, _: *ui_core.event_router.UiEvent) void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.click_calls += 1;
        }

        fn onEvent(
            ctx: ?*anyopaque,
            runtime_ptr: *ui_core.runtime.UiRuntime,
            node_id: ui_core.UiNodeId,
            event_attr: []const u8,
            handler_name: []const u8,
        ) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            if (std.mem.eql(u8, event_attr, "on_click") and std.mem.eql(u8, handler_name, "handle_click")) {
                try runtime_ptr.events.on(node_id, .click, false, onClick, self);
                self.attached_events += 1;
            }
        }
    };

    var hook_state = HookState{};
    const templates = [_]ui_markup.NamedTemplate{
        .{ .name = "hud_card", .template = &card_tmpl },
    };

    const src =
        \\<ui-document>
        \\  <panel id="root">
        \\    <label id="title" font_id="2" material_id="5">Title</label>
        \\    <panel id="popup" is_portal="true" behavior="pulse" />
        \\    <button id="btn" on_click="handle_click">Click</button>
        \\    <panel id="card_inst" template="hud_card" />
        \\  </panel>
        \\</ui-document>
    ;

    try ui_markup.parseIntoRuntime(testing.allocator, src, &rt, .{
        .ctx = &hook_state,
        .on_behavior = HookState.onBehavior,
        .on_event = HookState.onEvent,
        .component_registry = &reg,
        .templates = &templates,
    });

    const title_idx = rt.tree.findById("title").?;
    try testing.expectEqual(@as(u64, 2), rt.tree.nodes.items[title_idx].style.font_id);
    try testing.expectEqual(@as(u64, 5), rt.tree.nodes.items[title_idx].style.material_id);

    const popup_idx = rt.tree.findById("popup").?;
    try testing.expect(rt.tree.nodes.items[popup_idx].style.is_portal);

    try testing.expectEqual(@as(usize, 1), hook_state.attached_behaviors);
    try testing.expectEqual(@as(usize, 1), hook_state.attached_events);
    try testing.expectEqual(@as(usize, 1), mount_calls);

    const card_inst = reg.findByKey("card_inst").?;
    try testing.expect(card_inst.find("card_root") != null);
    try testing.expect(card_inst.find("title") != null);

    // Step runtime and verify attached behavior runs and attached click handler fires.
    _ = try rt.stepWithInput(null, null, null, null, 0.016, 400, 300, 1.0);
    try testing.expectEqual(@as(usize, 1), hook_state.behavior_updates);

    const btn_idx = rt.tree.findById("btn").?;
    const btn_id = rt.tree.idOf(btn_idx).?;
    var click_ev = ui_core.event_router.UiEvent{
        .kind = .click,
        .target = btn_id,
        .current_target = btn_id,
    };
    try rt.events.dispatch(&rt.tree, btn_idx, &click_ev);
    try testing.expectEqual(@as(usize, 1), hook_state.click_calls);
}

test "ui_markup validates ui-document tag matching, unknown templates, and numeric attributes" {
    // ui-document participates in tag-matching stack
    {
        var tree = ui_core.UiTree.init(testing.allocator);
        defer tree.deinit();
        try testing.expectError(error.UnclosedTag, ui_markup.parseIntoTree(testing.allocator, "<ui-document><panel id=\"a\" />", &tree));
    }
    {
        var tree = ui_core.UiTree.init(testing.allocator);
        defer tree.deinit();
        try testing.expectError(error.UnexpectedClosingTag, ui_markup.parseIntoTree(testing.allocator, "</ui-document>", &tree));
    }
    {
        var tree = ui_core.UiTree.init(testing.allocator);
        defer tree.deinit();
        try testing.expectError(error.MismatchedClosingTag, ui_markup.parseIntoTree(testing.allocator, "<ui-document></panel>", &tree));
    }

    // Unknown template returns error.UnknownTemplate in parseIntoRuntime
    {
        var rt = ui_core.runtime.UiRuntime.init(testing.allocator);
        defer rt.deinit();
        try testing.expectError(
            error.UnknownTemplate,
            ui_markup.parseIntoRuntime(testing.allocator, "<panel template=\"missing_tmpl\" />", &rt, .{}),
        );
    }
    {
        var rt = ui_core.runtime.UiRuntime.init(testing.allocator);
        defer rt.deinit();
        try testing.expectError(
            error.UnknownTemplate,
            ui_markup.parseIntoRuntime(testing.allocator, "<template name=\"missing_tmpl\" />", &rt, .{}),
        );
    }

    // Malformed numeric attributes return error.InvalidAttributeValue
    {
        var tree = ui_core.UiTree.init(testing.allocator);
        defer tree.deinit();
        try testing.expectError(error.InvalidAttributeValue, ui_markup.parseIntoTree(testing.allocator, "<panel corner-radius=\"abc\" />", &tree));
    }
    {
        var tree = ui_core.UiTree.init(testing.allocator);
        defer tree.deinit();
        try testing.expectError(error.InvalidAttributeValue, ui_markup.parseIntoTree(testing.allocator, "<panel opacity=\"nan\" />", &tree));
    }
    {
        var tree = ui_core.UiTree.init(testing.allocator);
        defer tree.deinit();
        try testing.expectError(error.InvalidAttributeValue, ui_markup.parseIntoTree(testing.allocator, "<label font-id=\"nope\">Hi</label>", &tree));
    }
    {
        var tree = ui_core.UiTree.init(testing.allocator);
        defer tree.deinit();
        try testing.expectError(error.InvalidAttributeValue, ui_markup.parseIntoTree(testing.allocator, "<label material-id=\"-1\">Hi</label>", &tree));
    }
}
