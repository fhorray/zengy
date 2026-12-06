//! General 2D Retained-Command Canvas (`UiCanvas`) for `ui_core`.
//!
//! Provides a lightweight, stateful 2D drawing API that emits backend-neutral
//! `graphics.DrawCommand` entries into an `std.ArrayList(graphics.DrawCommand)`.

const std = @import("std");
const graphics = @import("graphics");

/// Saved transformation, opacity, and clip-depth state on `UiCanvas`.
pub const CanvasState = struct {
    /// Horizontal translation in logical pixels.
    translate_x: f32 = 0.0,
    /// Vertical translation in logical pixels.
    translate_y: f32 = 0.0,
    /// Horizontal scale factor.
    scale_x: f32 = 1.0,
    /// Vertical scale factor.
    scale_y: f32 = 1.0,
    /// Multiplicative opacity in `[0.0, 1.0]`.
    opacity: f32 = 1.0,
    /// Number of active clip rectangles pushed at this state level.
    clip_depth: usize = 0,
};

/// Errors returned by `UiCanvas` state and clip stack operations.
pub const CanvasError = error{
    /// `restore()` was called when the state stack was empty.
    StateStackUnderflow,
    /// `save()` exceeded the maximum state stack capacity.
    StateStackOverflow,
    /// `popClip()` was called when no clip rectangle was active.
    ClipStackUnderflow,
} || std.mem.Allocator.Error;

/// Maximum number of nested `save()` / `restore()` states supported by `UiCanvas`.
pub const MAX_STATE_DEPTH: usize = 32;

/// Stateful 2D canvas that appends `graphics.DrawCommand` entries to an output list.
pub const UiCanvas = struct {
    /// Allocator used when appending to `out_cmds`.
    allocator: std.mem.Allocator,
    /// Destination command buffer.
    out_cmds: *std.ArrayList(graphics.DrawCommand),
    /// Current active transform, opacity, and clip depth.
    state: CanvasState = .{},
    /// Fixed-capacity stack of saved states.
    stack: [MAX_STATE_DEPTH]CanvasState = undefined,
    /// Current number of entries on `stack`.
    stack_len: usize = 0,

    /// Initializes a `UiCanvas` writing into `out_cmds` using `allocator`.
    pub fn init(allocator: std.mem.Allocator, out_cmds: *std.ArrayList(graphics.DrawCommand)) UiCanvas {
        return .{
            .allocator = allocator,
            .out_cmds = out_cmds,
        };
    }

    /// Pushes the current `CanvasState` onto the state stack.
    pub fn save(self: *UiCanvas) CanvasError!void {
        if (self.stack_len >= MAX_STATE_DEPTH) return error.StateStackOverflow;
        self.stack[self.stack_len] = self.state;
        self.stack_len += 1;
    }

    /// Restores the most recently saved `CanvasState`, popping any clips pushed since `save()`.
    pub fn restore(self: *UiCanvas) CanvasError!void {
        if (self.stack_len == 0) return error.StateStackUnderflow;
        const prev = self.stack[self.stack_len - 1];
        while (self.state.clip_depth > prev.clip_depth) {
            try self.out_cmds.append(self.allocator, .{ .clip_pop = {} });
            self.state.clip_depth -= 1;
        }
        self.stack_len -= 1;
        self.state = prev;
    }

    /// Translates subsequent drawing operations by `(dx, dy)` in current scaled coordinates.
    pub fn translate(self: *UiCanvas, dx: f32, dy: f32) void {
        self.state.translate_x += dx * self.state.scale_x;
        self.state.translate_y += dy * self.state.scale_y;
    }

    /// Scales subsequent drawing operations by `(sx, sy)`.
    pub fn scale(self: *UiCanvas, sx: f32, sy: f32) void {
        self.state.scale_x *= sx;
        self.state.scale_y *= sy;
    }

    /// Sets the active opacity multiplier, clamped to `[0.0, 1.0]`.
    pub fn setOpacity(self: *UiCanvas, alpha: f32) void {
        self.state.opacity = std.math.clamp(alpha, 0.0, 1.0);
    }

    /// Pushes a transformed clip rectangle onto the command buffer.
    pub fn pushClip(self: *UiCanvas, x: f32, y: f32, w: f32, h: f32) CanvasError!void {
        const tx = self.transformX(x);
        const ty = self.transformY(y);
        const tw = w * self.state.scale_x;
        const th = h * self.state.scale_y;
        try self.out_cmds.append(self.allocator, .{
            .clip_push = .{
                .x = tx,
                .y = ty,
                .width = @max(0.0, tw),
                .height = @max(0.0, th),
            },
        });
        self.state.clip_depth += 1;
    }

    /// Pops the most recently pushed clip rectangle.
    pub fn popClip(self: *UiCanvas) CanvasError!void {
        if (self.state.clip_depth == 0) return error.ClipStackUnderflow;
        try self.out_cmds.append(self.allocator, .{ .clip_pop = {} });
        self.state.clip_depth -= 1;
    }

    /// Emits a filled axis-aligned rectangle.
    pub fn fillRect(self: *UiCanvas, x: f32, y: f32, w: f32, h: f32, color: graphics.Color) CanvasError!void {
        const col = self.applyOpacity(color);
        if (col.a <= 0.0) return;
        try self.out_cmds.append(self.allocator, .{
            .rect = .{
                .x = self.transformX(x),
                .y = self.transformY(y),
                .width = @max(0.0, w * self.state.scale_x),
                .height = @max(0.0, h * self.state.scale_y),
                .color = col,
            },
        });
    }

    /// Emits a stroked rectangle outline with the given `thickness`.
    pub fn strokeRect(self: *UiCanvas, x: f32, y: f32, w: f32, h: f32, thickness: f32, color: graphics.Color) CanvasError!void {
        const t = @max(0.0, thickness);
        if (t <= 0.0 or w <= 0.0 or h <= 0.0) return;
        const col = self.applyOpacity(color);
        if (col.a <= 0.0) return;
        // Top, bottom, left, right edges
        try self.fillRect(x, y, w, t, color);
        try self.fillRect(x, y + h - t, w, t, color);
        try self.fillRect(x, y + t, t, @max(0.0, h - t * 2.0), color);
        try self.fillRect(x + w - t, y + t, t, @max(0.0, h - t * 2.0), color);
    }

    /// Emits a filled rounded rectangle with uniform corner `radius`.
    pub fn fillRoundedRect(self: *UiCanvas, x: f32, y: f32, w: f32, h: f32, radius: f32, color: graphics.Color) CanvasError!void {
        const col = self.applyOpacity(color);
        if (col.a <= 0.0) return;
        const r = @max(0.0, radius) * @min(self.state.scale_x, self.state.scale_y);
        try self.out_cmds.append(self.allocator, .{
            .rounded_rect = .{
                .x = self.transformX(x),
                .y = self.transformY(y),
                .width = @max(0.0, w * self.state.scale_x),
                .height = @max(0.0, h * self.state.scale_y),
                .color = col,
                .corner_radii = .{ r, r, r, r },
            },
        });
    }

    /// Emits a line segment from `(x0, y0)` to `(x1, y1)` using `DrawCommand.rect` segments.
    pub fn drawLine(self: *UiCanvas, x0: f32, y0: f32, x1: f32, y1: f32, thickness: f32, color: graphics.Color) CanvasError!void {
        if (thickness <= 0.0) return;
        const col = self.applyOpacity(color);
        if (col.a <= 0.0) return;
        const t = @max(1.0, thickness);
        const dx = x1 - x0;
        const dy = y1 - y0;
        const dist = @sqrt(dx * dx + dy * dy);
        if (dist <= 0.0001) {
            try self.fillRect(x0 - t * 0.5, y0 - t * 0.5, t, t, color);
            return;
        }
        // Axis-aligned fast path
        if (@abs(dy) <= 0.0001) {
            const min_x = @min(x0, x1);
            try self.fillRect(min_x, y0 - t * 0.5, @abs(dx), t, color);
            return;
        }
        if (@abs(dx) <= 0.0001) {
            const min_y = @min(y0, y1);
            try self.fillRect(x0 - t * 0.5, min_y, t, @abs(dy), color);
            return;
        }
        // Stepped quad segments along the line (inclusive of both endpoints)
        const steps: usize = @max(1, @as(usize, @intFromFloat(@ceil(dist / @max(1.0, t * 0.5)))));
        const inv_steps = 1.0 / @as(f32, @floatFromInt(steps));
        for (0..steps + 1) |i| {
            const f = @as(f32, @floatFromInt(i)) * inv_steps;
            const px = x0 + dx * f;
            const py = y0 + dy * f;
            try self.fillRect(px - t * 0.5, py - t * 0.5, t, t, color);
        }
    }

    /// Emits a smooth filled circle using a `DrawCommand.rounded_rect` with corner radius equal to `radius`.
    pub fn drawCircle(self: *UiCanvas, cx: f32, cy: f32, radius: f32, segments: u32, color: graphics.Color) CanvasError!void {
        if (radius <= 0.0 or segments == 0) return;
        try self.fillRoundedRect(cx - radius, cy - radius, radius * 2.0, radius * 2.0, radius, color);
    }

    /// Emits a circular arc from `start_rad` to `end_rad` using `segments` line segments.
    pub fn drawArc(
        self: *UiCanvas,
        cx: f32,
        cy: f32,
        radius: f32,
        start_rad: f32,
        end_rad: f32,
        segments: u32,
        thickness: f32,
        color: graphics.Color,
    ) CanvasError!void {
        if (radius <= 0.0 or segments == 0) return;
        const n = @max(1, segments);
        const span = end_rad - start_rad;
        const step = span / @as(f32, @floatFromInt(n));
        var prev_x = cx + @cos(start_rad) * radius;
        var prev_y = cy + @sin(start_rad) * radius;
        for (1..n + 1) |i| {
            const ang = start_rad + @as(f32, @floatFromInt(i)) * step;
            const nx = cx + @cos(ang) * radius;
            const ny = cy + @sin(ang) * radius;
            if (thickness >= 2.0) {
                const dx = nx - prev_x;
                const dy = ny - prev_y;
                const dist = @sqrt(dx * dx + dy * dy);
                const sub_steps: usize = @max(1, @as(usize, @intFromFloat(@ceil(dist / @max(1.0, thickness * 0.25)))));
                const inv_sub = 1.0 / @as(f32, @floatFromInt(sub_steps));
                for (0..sub_steps + 1) |si| {
                    const sf = @as(f32, @floatFromInt(si)) * inv_sub;
                    const px = prev_x + dx * sf;
                    const py = prev_y + dy * sf;
                    try self.fillRoundedRect(px - thickness * 0.5, py - thickness * 0.5, thickness, thickness, thickness * 0.5, color);
                }
            } else {
                try self.drawLine(prev_x, prev_y, nx, ny, thickness, color);
            }
            prev_x = nx;
            prev_y = ny;
        }
    }

    /// Emits a quadratic Bezier curve from `(p0x, p0y)` through control `(p1x, p1y)` to `(p2x, p2y)`.
    pub fn drawBezierQuadratic(
        self: *UiCanvas,
        p0x: f32,
        p0y: f32,
        p1x: f32,
        p1y: f32,
        p2x: f32,
        p2y: f32,
        segments: u32,
        thickness: f32,
        color: graphics.Color,
    ) CanvasError!void {
        if (segments == 0) return;
        const n = @max(1, segments);
        const inv_n = 1.0 / @as(f32, @floatFromInt(n));
        var prev_x = p0x;
        var prev_y = p0y;
        for (1..n + 1) |i| {
            const t = @as(f32, @floatFromInt(i)) * inv_n;
            const u = 1.0 - t;
            const nx = u * u * p0x + 2.0 * u * t * p1x + t * t * p2x;
            const ny = u * u * p0y + 2.0 * u * t * p1y + t * t * p2y;
            try self.drawLine(prev_x, prev_y, nx, ny, thickness, color);
            prev_x = nx;
            prev_y = ny;
        }
    }

    fn transformX(self: *const UiCanvas, x: f32) f32 {
        return self.state.translate_x + x * self.state.scale_x;
    }

    fn transformY(self: *const UiCanvas, y: f32) f32 {
        return self.state.translate_y + y * self.state.scale_y;
    }

    fn applyOpacity(self: *const UiCanvas, color: graphics.Color) graphics.Color {
        return .{
            .r = color.r,
            .g = color.g,
            .b = color.b,
            .a = color.a * self.state.opacity,
        };
    }
};
