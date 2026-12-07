//! Official HTML-like UI Markup Frontend (`official.ui.markup`).
//!
//! Translates declarative `<ui-document>` / `<panel>` / `<label>` / `<button>` /
//! `<text-input>` / `<virtual-list>` markup into `ui_core.UiTree` nodes.
//!
//! This frontend is completely optional and replaceable; `ui-core` and `src/core/`
//! have zero knowledge of HTML or markup syntax.

const std = @import("std");
const ui_core = @import("ui_core");

pub const MarkupError = error{
    MalformedTag,
    UnclosedTag,
    UnexpectedClosingTag,
    MismatchedClosingTag,
    OutOfMemory,
};

/// Callback invoked when a markup element specifies a `behavior="..."` attribute.
pub const BehaviorAttachFn = *const fn (
    ctx: ?*anyopaque,
    rt: *ui_core.runtime.UiRuntime,
    node_id: ui_core.UiNodeId,
    behavior_name: []const u8,
    attrs: []const u8,
) anyerror!void;

/// Callback invoked when a markup element specifies an `on_*="..."` or `on-*="..."` event attribute.
pub const EventAttachFn = *const fn (
    ctx: ?*anyopaque,
    rt: *ui_core.runtime.UiRuntime,
    node_id: ui_core.UiNodeId,
    event_attr: []const u8,
    handler_name: []const u8,
) anyerror!void;

/// Callback invoked when a markup element specifies a `template="..."` attribute (or `<template name="...">`).
/// Returns the instantiated root node index in `rt.tree`, or `null` if skipped.
pub const TemplateInstantiateFn = *const fn (
    ctx: ?*anyopaque,
    rt: *ui_core.runtime.UiRuntime,
    parent_idx: ?usize,
    template_name: []const u8,
    attrs: []const u8,
) anyerror!?usize;

/// Named `ComponentTemplate` entry for automatic `template="..."` instantiation in `parseIntoRuntime`.
pub const NamedTemplate = struct {
    name: []const u8,
    template: *const ui_core.template.ComponentTemplate,
};

/// External hooks and registries used by `parseIntoRuntime` to wire behaviors, events, and templates.
pub const MarkupRuntimeHooks = struct {
    ctx: ?*anyopaque = null,
    on_behavior: ?BehaviorAttachFn = null,
    on_event: ?EventAttachFn = null,
    on_template: ?TemplateInstantiateFn = null,
    /// Optional `ComponentRegistry` used when `on_template` is null to instantiate entries from `templates`.
    component_registry: ?*ui_core.template.ComponentRegistry = null,
    /// Named templates matched against `template="..."` when `on_template` is null.
    templates: []const NamedTemplate = &.{},
};

fn findTagEnd(source: []const u8, start: usize) ?usize {
    var i = start;
    var in_quote: ?u8 = null;
    while (i < source.len) : (i += 1) {
        const c = source[i];
        if (in_quote) |q| {
            if (c == '\\' and i + 1 < source.len) {
                i += 1;
            } else if (c == q) {
                in_quote = null;
            }
        } else {
            if (c == '"' or c == '\'') {
                in_quote = c;
            } else if (c == '>') {
                return i;
            }
        }
    }
    return null;
}

fn extractAttr(attrs: []const u8, key: []const u8) []const u8 {
    var i: usize = 0;
    while (i < attrs.len) {
        while (i < attrs.len and std.ascii.isWhitespace(attrs[i])) : (i += 1) {}
        if (i >= attrs.len) break;

        const key_start = i;
        while (i < attrs.len and attrs[i] != '=' and !std.ascii.isWhitespace(attrs[i])) : (i += 1) {}
        const attr_key = attrs[key_start..i];
        while (i < attrs.len and std.ascii.isWhitespace(attrs[i])) : (i += 1) {}

        var val: []const u8 = "";
        if (i < attrs.len and attrs[i] == '=') {
            i += 1;
            while (i < attrs.len and std.ascii.isWhitespace(attrs[i])) : (i += 1) {}
            if (i >= attrs.len) break;

            if (attrs[i] == '"' or attrs[i] == '\'') {
                const quote = attrs[i];
                i += 1;
                const val_start = i;
                while (i < attrs.len and attrs[i] != quote) {
                    if (attrs[i] == '\\' and i + 1 < attrs.len) {
                        i += 2;
                    } else {
                        i += 1;
                    }
                }
                val = attrs[val_start..i];
                if (i < attrs.len and attrs[i] == quote) i += 1;
            } else {
                const val_start = i;
                while (i < attrs.len and !std.ascii.isWhitespace(attrs[i])) : (i += 1) {}
                val = attrs[val_start..i];
            }
        }

        if (std.mem.eql(u8, attr_key, key)) {
            return val;
        }
    }
    return "";
}

fn extractAttrAny(attrs: []const u8, keys: []const []const u8) []const u8 {
    for (keys) |key| {
        const val = extractAttr(attrs, key);
        if (val.len > 0) return val;
    }
    return "";
}

fn scanEventAttrs(
    attrs: []const u8,
    rt: *ui_core.runtime.UiRuntime,
    node_id: ui_core.UiNodeId,
    on_event: EventAttachFn,
    ctx: ?*anyopaque,
) !void {
    var i: usize = 0;
    while (i < attrs.len) {
        while (i < attrs.len and std.ascii.isWhitespace(attrs[i])) : (i += 1) {}
        if (i >= attrs.len) break;

        const key_start = i;
        while (i < attrs.len and attrs[i] != '=' and !std.ascii.isWhitespace(attrs[i])) : (i += 1) {}
        const attr_key = attrs[key_start..i];
        while (i < attrs.len and std.ascii.isWhitespace(attrs[i])) : (i += 1) {}

        var val: []const u8 = "";
        if (i < attrs.len and attrs[i] == '=') {
            i += 1;
            while (i < attrs.len and std.ascii.isWhitespace(attrs[i])) : (i += 1) {}
            if (i >= attrs.len) break;

            if (attrs[i] == '"' or attrs[i] == '\'') {
                const quote = attrs[i];
                i += 1;
                const val_start = i;
                while (i < attrs.len and attrs[i] != quote) {
                    if (attrs[i] == '\\' and i + 1 < attrs.len) {
                        i += 2;
                    } else {
                        i += 1;
                    }
                }
                val = attrs[val_start..i];
                if (i < attrs.len and attrs[i] == quote) i += 1;
            } else {
                const val_start = i;
                while (i < attrs.len and !std.ascii.isWhitespace(attrs[i])) : (i += 1) {}
                val = attrs[val_start..i];
            }
        }

        if (val.len > 0 and (std.mem.startsWith(u8, attr_key, "on_") or std.mem.startsWith(u8, attr_key, "on-"))) {
            try on_event(ctx, rt, node_id, attr_key, val);
        }
    }
}

fn attachRuntimeNodeHooks(
    rt: *ui_core.runtime.UiRuntime,
    node_idx: usize,
    attrs: []const u8,
    hooks: MarkupRuntimeHooks,
) !void {
    const node_id = rt.tree.idOf(node_idx) orelse return;
    const behavior_name = extractAttr(attrs, "behavior");
    if (behavior_name.len > 0) {
        if (hooks.on_behavior) |on_behavior| {
            try on_behavior(hooks.ctx, rt, node_id, behavior_name, attrs);
        }
    }
    if (hooks.on_event) |on_event| {
        try scanEventAttrs(attrs, rt, node_id, on_event, hooks.ctx);
    }
}

fn instantiateTemplateFromHooks(
    rt: *ui_core.runtime.UiRuntime,
    parent: ?usize,
    template_name: []const u8,
    id: []const u8,
    attrs: []const u8,
    hooks: MarkupRuntimeHooks,
) !usize {
    if (hooks.on_template) |on_template| {
        return (try on_template(hooks.ctx, rt, parent, template_name, attrs)) orelse error.UnknownTemplate;
    }
    if (hooks.component_registry) |reg| {
        for (hooks.templates) |entry| {
            if (std.mem.eql(u8, entry.name, template_name)) {
                const inst = try reg.instantiate(&rt.tree, parent, entry.template, .{
                    .stable_key = if (id.len > 0) id else null,
                });
                return rt.tree.resolveId(inst.root_id) orelse error.UnknownTemplate;
            }
        }
    }
    return error.UnknownTemplate;
}

/// Parses a minimal HTML-like markup document into a UiTree IR.
pub fn parseIntoTree(allocator: std.mem.Allocator, source: []const u8, tree: *ui_core.UiTree) !void {
    try parseInternal(allocator, source, tree, null, .{});
}

/// Parses a minimal HTML-like markup document into a `UiRuntime` tree while wiring
/// `template`, `behavior`, and `on_*` / `on-*` event attributes via `hooks`.
pub fn parseIntoRuntime(
    allocator: std.mem.Allocator,
    source: []const u8,
    rt: *ui_core.runtime.UiRuntime,
    hooks: MarkupRuntimeHooks,
) !void {
    rt.bindTreeHooks();
    try parseInternal(allocator, source, &rt.tree, rt, hooks);
}

fn parseInternal(
    allocator: std.mem.Allocator,
    source: []const u8,
    tree: *ui_core.UiTree,
    maybe_rt: ?*ui_core.runtime.UiRuntime,
    hooks: MarkupRuntimeHooks,
) !void {
    const StackEntry = struct {
        idx: ?usize,
        tag_name: []const u8,
    };
    var stack: std.ArrayList(StackEntry) = .empty;
    defer stack.deinit(allocator);

    var i: usize = 0;
    while (i < source.len) {
        const lt = std.mem.indexOfScalarPos(u8, source, i, '<') orelse break;
        if (lt + 4 <= source.len and std.mem.eql(u8, source[lt + 1 .. lt + 4], "!--")) {
            const comment_end = std.mem.indexOfPos(u8, source, lt + 4, "-->") orelse return error.MalformedTag;
            i = comment_end + 3;
            continue;
        }
        const gt = findTagEnd(source, lt + 1) orelse return error.MalformedTag;
        const tag_body = std.mem.trim(u8, source[lt + 1 .. gt], " \t\r\n");
        i = gt + 1;

        if (tag_body.len == 0) continue;

        if (tag_body[0] == '/') {
            const close_name = std.mem.trim(u8, tag_body[1..], " \t\r\n");
            if (stack.items.len == 0) return error.UnexpectedClosingTag;
            const top = stack.pop().?;
            if (!std.mem.eql(u8, top.tag_name, close_name)) return error.MismatchedClosingTag;
            continue;
        }

        const self_closing = tag_body[tag_body.len - 1] == '/';
        const clean_body = if (self_closing) std.mem.trimEnd(u8, tag_body[0 .. tag_body.len - 1], " \t") else tag_body;
        if (clean_body.len == 0) continue;

        var space_idx: usize = 0;
        while (space_idx < clean_body.len and !std.ascii.isWhitespace(clean_body[space_idx])) : (space_idx += 1) {}
        const tag_name = clean_body[0..space_idx];
        const attrs = if (space_idx < clean_body.len) clean_body[space_idx + 1 ..] else "";

        if (std.mem.eql(u8, tag_name, "ui-document")) {
            if (!self_closing) {
                try stack.append(allocator, .{ .idx = null, .tag_name = tag_name });
            }
            continue;
        }

        const id = extractAttr(attrs, "id");
        const action = extractAttr(attrs, "action");
        var text = extractAttr(attrs, "text");

        // Capture inner text for <label>...</label> or <button>...</button>
        if (!self_closing and text.len == 0) {
            if (std.mem.indexOfScalarPos(u8, source, i, '<')) |next_lt| {
                const candidate = std.mem.trim(u8, source[i..next_lt], " \t\r\n");
                if (candidate.len > 0) {
                    text = candidate;
                }
            }
        }

        var parent: ?usize = null;
        var s_idx = stack.items.len;
        while (s_idx > 0) {
            s_idx -= 1;
            if (stack.items[s_idx].idx) |p_idx| {
                parent = p_idx;
                break;
            }
        }

        const template_attr = extractAttr(attrs, "template");
        const template_name = if (template_attr.len > 0)
            template_attr
        else if (std.mem.eql(u8, tag_name, "template"))
            extractAttr(attrs, "name")
        else
            "";

        if (template_name.len > 0) {
            if (maybe_rt) |rt| {
                const inst_idx = try instantiateTemplateFromHooks(rt, parent, template_name, id, attrs, hooks);
                try attachRuntimeNodeHooks(rt, inst_idx, attrs, hooks);
                if (!self_closing) {
                    try stack.append(allocator, .{ .idx = inst_idx, .tag_name = tag_name });
                }
                continue;
            }
        }

        const kind: ?ui_core.NodeKind = if (std.mem.eql(u8, tag_name, "panel") or
            std.mem.eql(u8, tag_name, "pane") or
            std.mem.eql(u8, tag_name, "group"))
            .panel
        else if (std.mem.eql(u8, tag_name, "label"))
            .label
        else if (std.mem.eql(u8, tag_name, "button") or
            std.mem.eql(u8, tag_name, "checkbox") or
            std.mem.eql(u8, tag_name, "radio") or
            std.mem.eql(u8, tag_name, "switch"))
            .button
        else if (std.mem.eql(u8, tag_name, "text-input"))
            .textbox
        else if (std.mem.eql(u8, tag_name, "virtual-list") or
            std.mem.eql(u8, tag_name, "list-view"))
            .virtual_list
        else if (std.mem.eql(u8, tag_name, "slider") or
            std.mem.eql(u8, tag_name, "number-input") or
            std.mem.eql(u8, tag_name, "color-input"))
            .custom
        else
            null;

        if (kind) |k| {
            var style: ui_core.UiStyle = .{};
            const cr_str = extractAttr(attrs, "corner-radius");
            if (cr_str.len > 0) {
                const cr = std.fmt.parseFloat(f32, cr_str) catch return error.InvalidAttributeValue;
                if (!std.math.isFinite(cr)) return error.InvalidAttributeValue;
                style.corner_radii = .{ cr, cr, cr, cr };
            }
            const op_str = extractAttr(attrs, "opacity");
            if (op_str.len > 0) {
                const op = std.fmt.parseFloat(f32, op_str) catch return error.InvalidAttributeValue;
                if (!std.math.isFinite(op)) return error.InvalidAttributeValue;
                style.opacity = op;
            }
            const ta_str = extractAttr(attrs, "text-align");
            if (std.mem.eql(u8, ta_str, "center")) style.text_align = .center else if (std.mem.eql(u8, ta_str, "right")) style.text_align = .right else if (std.mem.eql(u8, ta_str, "left")) style.text_align = .left;
            const dir_str = extractAttr(attrs, "direction");
            if (std.mem.eql(u8, dir_str, "row")) style.direction = .row else if (std.mem.eql(u8, dir_str, "column")) style.direction = .column;
            const font_id_str = extractAttrAny(attrs, &.{ "font_id", "font-id" });
            if (font_id_str.len > 0) {
                style.font_id = std.fmt.parseInt(u64, font_id_str, 10) catch return error.InvalidAttributeValue;
            }
            const mat_id_str = extractAttrAny(attrs, &.{ "material_id", "material-id" });
            if (mat_id_str.len > 0) {
                style.material_id = std.fmt.parseInt(u64, mat_id_str, 10) catch return error.InvalidAttributeValue;
            }
            const portal_str = extractAttrAny(attrs, &.{ "is_portal", "is-portal" });
            if (std.mem.eql(u8, portal_str, "true")) {
                style.is_portal = true;
            }

            const node_idx = try tree.createNode(parent, .{
                .id = id,
                .kind = k,
                .text = text,
                .action = action,
                .style = style,
                .focusable = std.mem.eql(u8, extractAttr(attrs, "focusable"), "true"),
                .scrollable = std.mem.eql(u8, extractAttr(attrs, "scrollable"), "true"),
                .rich_text = std.mem.eql(u8, extractAttr(attrs, "rich-text"), "true"),
            });
            if (maybe_rt) |rt| {
                try attachRuntimeNodeHooks(rt, node_idx, attrs, hooks);
            }
            if (!self_closing) {
                try stack.append(allocator, .{ .idx = node_idx, .tag_name = tag_name });
            }
        } else if (!self_closing) {
            try stack.append(allocator, .{ .idx = null, .tag_name = tag_name });
        }
    }
    if (stack.items.len > 0) return error.UnclosedTag;
}
