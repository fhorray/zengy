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

/// Parses a minimal HTML-like markup document into a UiTree IR.
pub fn parseIntoTree(allocator: std.mem.Allocator, source: []const u8, tree: *ui_core.UiTree) !void {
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
            if (std.mem.eql(u8, close_name, "ui-document")) {
                continue;
            }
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
                if (std.fmt.parseFloat(f32, cr_str)) |cr| {
                    style.corner_radii = .{ cr, cr, cr, cr };
                } else |_| {}
            }
            const op_str = extractAttr(attrs, "opacity");
            if (op_str.len > 0) {
                if (std.fmt.parseFloat(f32, op_str)) |op| {
                    style.opacity = op;
                } else |_| {}
            }
            const ta_str = extractAttr(attrs, "text-align");
            if (std.mem.eql(u8, ta_str, "center")) style.text_align = .center else if (std.mem.eql(u8, ta_str, "right")) style.text_align = .right else if (std.mem.eql(u8, ta_str, "left")) style.text_align = .left;
            const dir_str = extractAttr(attrs, "direction");
            if (std.mem.eql(u8, dir_str, "row")) style.direction = .row else if (std.mem.eql(u8, dir_str, "column")) style.direction = .column;

            var parent: ?usize = null;
            var s_idx = stack.items.len;
            while (s_idx > 0) {
                s_idx -= 1;
                if (stack.items[s_idx].idx) |p_idx| {
                    parent = p_idx;
                    break;
                }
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
            if (!self_closing) {
                try stack.append(allocator, .{ .idx = node_idx, .tag_name = tag_name });
            }
        } else if (!self_closing) {
            try stack.append(allocator, .{ .idx = null, .tag_name = tag_name });
        }
    }
    if (stack.items.len > 0) return error.UnclosedTag;
}
