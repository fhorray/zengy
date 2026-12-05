//! Animation service, public system sets, playback advancement, and ECS target application.

const std = @import("std");
const engine = @import("engine");
const scene = @import("scene");
const LocalTransform3D = scene.incremental.LocalTransform3D;
const clip_mod = @import("clip.zig");
const player_mod = @import("player.zig");

pub const SetAdvance = engine.scheduler.SystemSet("animation.advance");
pub const SetApply = engine.scheduler.SystemSet("animation.apply");

/// Event payload posted to `EventBus` under `"animation.event"` when a clip event is crossed.
pub const AnimationEventPayload = struct {
    player: engine.EntityHandle,
    clip_id: u64,
    time_s: f32,
    weight: f32,
};

/// Host-facing animation registry (`engine.animation/1`) owning registered `AnimationClip`s.
pub const AnimationService = struct {
    const ClipEntry = struct {
        clip: clip_mod.AnimationClip,
        ref_count: u32 = 1,
    };

    allocator: std.mem.Allocator,
    clips: std.AutoHashMapUnmanaged(u64, ClipEntry) = .empty,
    next_clip_id: u64 = 1,

    pub fn init(allocator: std.mem.Allocator) AnimationService {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *AnimationService) void {
        var it = self.clips.valueIterator();
        while (it.next()) |e| e.clip.deinit();
        self.clips.deinit(self.allocator);
    }

    /// Transfers ownership of `clip` into the registry with ref_count = 1 and returns its `clip_id`.
    pub fn registerClip(self: *AnimationService, clip: clip_mod.AnimationClip) !u64 {
        const id = self.next_clip_id;
        self.next_clip_id += 1;
        try self.clips.put(self.allocator, id, .{ .clip = clip, .ref_count = 1 });
        return id;
    }

    pub fn getClip(self: *const AnimationService, clip_id: u64) ?*const clip_mod.AnimationClip {
        if (self.clips.getPtr(clip_id)) |e| return &e.clip;
        return null;
    }

    /// Increments the reference count for `clip_id`. Returns false if not found.
    pub fn retainClip(self: *AnimationService, clip_id: u64) bool {
        if (self.clips.getPtr(clip_id)) |e| {
            e.ref_count += 1;
            return true;
        }
        return false;
    }

    /// Decrements the reference count for `clip_id`, destroying the clip when it reaches 0.
    pub fn releaseClip(self: *AnimationService, clip_id: u64) bool {
        if (self.clips.getPtr(clip_id)) |e| {
            if (e.ref_count > 1) {
                e.ref_count -= 1;
                return false;
            }
        } else {
            return false;
        }
        return self.destroyClipEntry(clip_id);
    }

    /// Releases one reference to `clip_id` (respecting `ref_count`).
    pub fn removeClip(self: *AnimationService, clip_id: u64) bool {
        return self.releaseClip(clip_id);
    }

    fn destroyClipEntry(self: *AnimationService, clip_id: u64) bool {
        if (self.clips.fetchRemove(clip_id)) |kv| {
            var c = kv.value.clip;
            c.deinit();
            return true;
        }
        return false;
    }
};

fn advanceClock(ctx: *engine.SystemContext, clock: player_mod.AnimationClock, dt: f32) !void {
    const svc = ctx.resources.get(AnimationService) orelse return;
    if (!std.math.isFinite(dt) or dt <= 0.0) return;

    var q = try ctx.query(.{
        .write = .{player_mod.AnimationPlayer},
        .optional = .{player_mod.AnimationTransitions},
    });
    defer q.deinit();
    while (q.next()) |row| {
        const player = row.write(player_mod.AnimationPlayer);
        if (player.clock != clock) continue;
        if (ctx.world.get(row.entity, player_mod.AnimationTransitions)) |trans| {
            trans.update(player, dt);
        }

        for (player.active[0..player.active_count]) |*act| {
            if (!std.math.isFinite(act.weight)) act.weight = 0.0;
            if (!std.math.isFinite(act.seek_time)) act.seek_time = 0.0;
            if (act.paused or act.completed or !std.math.isFinite(act.speed) or act.speed == 0.0) continue;
            const c = svc.getClip(act.clip_id) orelse continue;
            if (!std.math.isFinite(c.duration_s) or c.duration_s <= 0.0) {
                if (act.mode == .once) act.completed = true;
                continue;
            }
            const prev_t = std.math.clamp(act.seek_time, 0.0, c.duration_s);
            act.last_seek_time = prev_t;
            var next_t = prev_t + dt * act.speed;
            if (!std.math.isFinite(next_t)) continue;

            switch (act.mode) {
                .once => {
                    if (next_t >= c.duration_s) {
                        next_t = c.duration_s;
                        act.completed = true;
                    } else if (next_t < 0.0) {
                        next_t = 0.0;
                        act.completed = true;
                    }
                    try emitCrossedEvents(ctx, row.entity, act.clip_id, c, prev_t, next_t, act.weight);
                },
                .looping => {
                    if (act.speed > 0.0 and next_t >= c.duration_s) {
                        try emitCrossedEvents(ctx, row.entity, act.clip_id, c, prev_t, c.duration_s, act.weight);
                        const total_loops_f = @floor(next_t / c.duration_s);
                        const full_loops: usize = if (std.math.isFinite(total_loops_f) and total_loops_f > 1.0)
                            @intFromFloat(@min(@max(total_loops_f - 1.0, 0.0), 16.0))
                        else
                            0;
                        if (c.events.items.len > 0) {
                            for (0..full_loops) |_| {
                                try emitCrossedEvents(ctx, row.entity, act.clip_id, c, 0.0, c.duration_s, act.weight);
                            }
                        }
                        next_t = @mod(next_t, c.duration_s);
                        try emitCrossedEvents(ctx, row.entity, act.clip_id, c, 0.0, next_t, act.weight);
                    } else if (act.speed < 0.0 and next_t < 0.0) {
                        try emitCrossedEvents(ctx, row.entity, act.clip_id, c, prev_t, 0.0, act.weight);
                        const full_loops_f = @floor((-next_t) / c.duration_s);
                        const full_loops: usize = if (std.math.isFinite(full_loops_f))
                            @intFromFloat(@min(@max(full_loops_f, 0.0), 16.0))
                        else
                            0;
                        if (c.events.items.len > 0) {
                            for (0..full_loops) |_| {
                                try emitCrossedEvents(ctx, row.entity, act.clip_id, c, c.duration_s, 0.0, act.weight);
                            }
                        }
                        next_t = @mod(next_t, c.duration_s);
                        if (next_t < 0.0) next_t += c.duration_s;
                        if (next_t > 0.0) {
                            try emitCrossedEvents(ctx, row.entity, act.clip_id, c, c.duration_s, next_t, act.weight);
                        }
                    } else {
                        try emitCrossedEvents(ctx, row.entity, act.clip_id, c, prev_t, next_t, act.weight);
                    }
                },
            }
            act.seek_time = next_t;
        }
    }
}

fn emitCrossedEvents(
    ctx: *engine.SystemContext,
    player_entity: engine.EntityHandle,
    clip_id: u64,
    c: *const clip_mod.AnimationClip,
    t0: f32,
    t1: f32,
    weight: f32,
) !void {
    const lo = @min(t0, t1);
    const hi = @max(t0, t1);
    const forward = t1 >= t0;
    const len = c.events.items.len;
    for (0..len) |idx| {
        const ev = c.events.items[if (forward) idx else (len - 1 - idx)];
        const hit = if (forward)
            (ev.time_s >= lo and ev.time_s <= hi and (ev.time_s > lo or t0 == 0.0))
        else
            (ev.time_s >= lo and ev.time_s <= hi and (ev.time_s < hi or t0 == c.duration_s));
        if (hit) {
            const fallback_payload = AnimationEventPayload{
                .player = player_entity,
                .clip_id = clip_id,
                .time_s = ev.time_s,
                .weight = weight,
            };
            try ctx.events.post(.{
                .name = if (ev.name.len > 0) ev.name else "animation.event",
                .payload = if (ev.payload.len > 0) ev.payload else std.mem.asBytes(&fallback_payload),
                .entity_handle = @bitCast(player_entity),
            });
        }
    }
}

fn quatMul(a: [4]f32, b: [4]f32) [4]f32 {
    return .{
        a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
        a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
        a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
        a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2],
    };
}

const EvalResult = struct {
    sample: clip_mod.TargetSample = .{},
    translation_weight: f32 = 0.0,
    rotation_weight: f32 = 0.0,
    scale_weight: f32 = 0.0,
};

/// Evaluates an `AnimationGraph` node for `target` (respecting `AnimationMask`, `.blend`, and `.add`).
pub fn evaluateGraphNode(
    graph: *const player_mod.AnimationGraph,
    svc: *const AnimationService,
    player_opt: ?*const player_mod.AnimationPlayer,
    node_idx: usize,
    target: clip_mod.TargetId,
    depth: usize,
) clip_mod.TargetSample {
    var memo: [player_mod.AnimationGraph.MAX_NODES]?EvalResult = @splat(null);
    return evalGraphNodeImpl(graph, svc, player_opt, node_idx, target, depth, 0, &memo).sample;
}

fn evalGraphNodeImpl(
    graph: *const player_mod.AnimationGraph,
    svc: *const AnimationService,
    player_opt: ?*const player_mod.AnimationPlayer,
    node_idx: usize,
    target: clip_mod.TargetId,
    depth: usize,
    visited_mask: u32,
    memo: *[player_mod.AnimationGraph.MAX_NODES]?EvalResult,
) EvalResult {
    if (node_idx >= graph.node_count or depth >= player_mod.AnimationGraph.MAX_NODES) return .{};
    if (memo[node_idx]) |cached| return cached;
    const bit: u32 = @as(u32, 1) << @intCast(node_idx);
    if ((visited_mask & bit) != 0) return .{};
    const next_mask = visited_mask | bit;
    const res: EvalResult = switch (graph.nodes[node_idx]) {
        .clip => |cn| blk: {
            if (!std.math.isFinite(cn.weight) or cn.weight <= 0.0) break :blk .{};
            if (cn.mask) |*m| {
                if (!m.allows(target)) break :blk .{};
            }
            const c = svc.getClip(cn.clip_id) orelse break :blk .{};
            var t: f32 = 0.0;
            var act_w: f32 = 1.0;
            if (player_opt) |pl| {
                var found = false;
                for (pl.active[0..pl.active_count]) |act| {
                    if (act.clip_id == cn.clip_id) {
                        if (!std.math.isFinite(act.weight) or act.weight <= 0.0) break :blk .{};
                        t = act.seek_time;
                        act_w = act.weight;
                        found = true;
                        break;
                    }
                }
                if (!found) break :blk .{};
            }
            const s = c.sampleTarget(target, t);
            const eff_w = cn.weight * act_w;
            break :blk .{
                .sample = s,
                .translation_weight = if (s.has_translation) eff_w else 0.0,
                .rotation_weight = if (s.has_rotation) eff_w else 0.0,
                .scale_weight = if (s.has_scale) eff_w else 0.0,
            };
        },
        .blend => |bn| blk: {
            const ra = evalGraphNodeImpl(graph, svc, player_opt, bn.a, target, depth + 1, next_mask, memo);
            const rb = evalGraphNodeImpl(graph, svc, player_opt, bn.b, target, depth + 1, next_mask, memo);
            const bw = std.math.clamp(bn.weight, 0.0, 1.0);
            const sa = ra.sample;
            const sb = rb.sample;
            var out = clip_mod.TargetSample{};

            const tw_a = ra.translation_weight * (1.0 - bw);
            const tw_b = rb.translation_weight * bw;
            const tw_total = tw_a + tw_b;
            if (tw_total > 0.0) {
                out.has_translation = true;
                if (tw_b <= 0.0) {
                    out.translation = sa.translation;
                } else if (tw_a <= 0.0) {
                    out.translation = sb.translation;
                } else {
                    const wt = tw_b / tw_total;
                    out.translation = .{
                        sa.translation[0] + (sb.translation[0] - sa.translation[0]) * wt,
                        sa.translation[1] + (sb.translation[1] - sa.translation[1]) * wt,
                        sa.translation[2] + (sb.translation[2] - sa.translation[2]) * wt,
                    };
                }
            }

            const rw_a = ra.rotation_weight * (1.0 - bw);
            const rw_b = rb.rotation_weight * bw;
            const rw_total = rw_a + rw_b;
            if (rw_total > 0.0) {
                out.has_rotation = true;
                if (rw_b <= 0.0) {
                    out.rotation = sa.rotation;
                } else if (rw_a <= 0.0) {
                    out.rotation = sb.rotation;
                } else {
                    out.rotation = clip_mod.slerp(sa.rotation, sb.rotation, rw_b / rw_total);
                }
            }

            const sw_a = ra.scale_weight * (1.0 - bw);
            const sw_b = rb.scale_weight * bw;
            const sw_total = sw_a + sw_b;
            if (sw_total > 0.0) {
                out.has_scale = true;
                if (sw_b <= 0.0) {
                    out.scale = sa.scale;
                } else if (sw_a <= 0.0) {
                    out.scale = sb.scale;
                } else {
                    const ws = sw_b / sw_total;
                    out.scale = .{
                        sa.scale[0] + (sb.scale[0] - sa.scale[0]) * ws,
                        sa.scale[1] + (sb.scale[1] - sa.scale[1]) * ws,
                        sa.scale[2] + (sb.scale[2] - sa.scale[2]) * ws,
                    };
                }
            }

            break :blk .{
                .sample = out,
                .translation_weight = tw_total,
                .rotation_weight = rw_total,
                .scale_weight = sw_total,
            };
        },
        .add => |an| blk: {
            const r_base = evalGraphNodeImpl(graph, svc, player_opt, an.base, target, depth + 1, next_mask, memo);
            if (!std.math.isFinite(an.weight) or an.weight == 0.0) break :blk r_base;
            const r_add = evalGraphNodeImpl(graph, svc, player_opt, an.additive, target, depth + 1, next_mask, memo);
            var base = r_base.sample;
            const add_s = r_add.sample;
            const wt = an.weight * r_add.translation_weight;
            if (add_s.has_translation and base.has_translation and std.math.isFinite(wt) and wt > 0.0) {
                base.translation = .{
                    base.translation[0] + add_s.translation[0] * wt,
                    base.translation[1] + add_s.translation[1] * wt,
                    base.translation[2] + add_s.translation[2] * wt,
                };
            }
            const wr = an.weight * r_add.rotation_weight;
            if (add_s.has_rotation and base.has_rotation and std.math.isFinite(wr) and wr > 0.0) {
                const scaled_rot = clip_mod.slerp(.{ 0, 0, 0, 1 }, add_s.rotation, std.math.clamp(wr, 0.0, 1.0));
                base.rotation = quatMul(base.rotation, scaled_rot);
            }
            const ws = an.weight * r_add.scale_weight;
            if (add_s.has_scale and base.has_scale and std.math.isFinite(ws) and ws > 0.0) {
                base.scale = .{
                    base.scale[0] + (add_s.scale[0] - 1.0) * ws,
                    base.scale[1] + (add_s.scale[1] - 1.0) * ws,
                    base.scale[2] + (add_s.scale[2] - 1.0) * ws,
                };
            }
            break :blk .{
                .sample = base,
                .translation_weight = r_base.translation_weight,
                .rotation_weight = r_base.rotation_weight,
                .scale_weight = r_base.scale_weight,
            };
        },
    };
    memo[node_idx] = res;
    return res;
}

fn applyClock(ctx: *engine.SystemContext, clock: player_mod.AnimationClock) !void {
    const svc = ctx.resources.get(AnimationService) orelse return;

    var q = try ctx.query(.{
        .read = .{player_mod.AnimationTarget},
        .write = .{LocalTransform3D},
    });
    defer q.deinit();
    while (q.next()) |row| {
        const target = row.read(player_mod.AnimationTarget);
        const player = ctx.world.getConst(target.player, player_mod.AnimationPlayer) orelse continue;
        if (player.clock != clock) continue;

        if (player.active_count == 0) continue;

        if (ctx.world.getConst(target.player, player_mod.AnimationGraph)) |graph| {
            if (graph.node_count > 0) {
                const root_node = graph.output_node orelse (graph.node_count - 1);
                const s = evaluateGraphNode(graph, svc, player, root_node, target.id, 0);
                const lxf = row.write(LocalTransform3D);
                if (s.has_translation) lxf.translation = s.translation;
                if (s.has_rotation) lxf.rotation = s.rotation;
                if (s.has_scale) lxf.scale = s.scale;
                continue;
            }
        }

        var sum_t = [3]f32{ 0, 0, 0 };
        var w_t: f32 = 0.0;
        var sum_s = [3]f32{ 0, 0, 0 };
        var w_s: f32 = 0.0;
        var acc_r = [4]f32{ 0, 0, 0, 1 };
        var w_r: f32 = 0.0;

        for (player.active[0..player.active_count]) |act| {
            if (act.weight <= 0.0) continue;
            const c = svc.getClip(act.clip_id) orelse continue;
            const sample = c.sampleTarget(target.id, act.seek_time);

            if (sample.has_translation) {
                sum_t[0] += sample.translation[0] * act.weight;
                sum_t[1] += sample.translation[1] * act.weight;
                sum_t[2] += sample.translation[2] * act.weight;
                w_t += act.weight;
            }
            if (sample.has_scale) {
                sum_s[0] += sample.scale[0] * act.weight;
                sum_s[1] += sample.scale[1] * act.weight;
                sum_s[2] += sample.scale[2] * act.weight;
                w_s += act.weight;
            }
            if (sample.has_rotation) {
                if (w_r == 0.0) {
                    acc_r = sample.rotation;
                    w_r = act.weight;
                } else {
                    const blend_alpha = act.weight / (w_r + act.weight);
                    acc_r = clip_mod.slerp(acc_r, sample.rotation, blend_alpha);
                    w_r += act.weight;
                }
            }
        }

        const lxf = row.write(LocalTransform3D);
        if (w_t > 0.0) {
            lxf.translation = .{ sum_t[0] / w_t, sum_t[1] / w_t, sum_t[2] / w_t };
        }
        if (w_r > 0.0) {
            lxf.rotation = acc_r;
        }
        if (w_s > 0.0) {
            lxf.scale = .{ sum_s[0] / w_s, sum_s[1] / w_s, sum_s[2] / w_s };
        }
    }
}

pub fn animationAdvanceFrameSystem(ctx: *engine.SystemContext) !void {
    try advanceClock(ctx, .frame, ctx.dt);
}

pub fn animationApplyFrameSystem(ctx: *engine.SystemContext) !void {
    try applyClock(ctx, .frame);
}

pub fn animationAdvanceFixedSystem(ctx: *engine.SystemContext) !void {
    try advanceClock(ctx, .fixed, ctx.fixedDeltaSeconds());
}

pub fn animationApplyFixedSystem(ctx: *engine.SystemContext) !void {
    try applyClock(ctx, .fixed);
}
