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
    allocator: std.mem.Allocator,
    clips: std.AutoHashMapUnmanaged(u64, clip_mod.AnimationClip) = .empty,
    next_clip_id: u64 = 1,

    pub fn init(allocator: std.mem.Allocator) AnimationService {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *AnimationService) void {
        var it = self.clips.valueIterator();
        while (it.next()) |c| c.deinit();
        self.clips.deinit(self.allocator);
    }

    /// Transfers ownership of `clip` into the registry and returns its `clip_id`.
    pub fn registerClip(self: *AnimationService, clip: clip_mod.AnimationClip) !u64 {
        const id = self.next_clip_id;
        self.next_clip_id += 1;
        try self.clips.put(self.allocator, id, clip);
        return id;
    }

    pub fn getClip(self: *const AnimationService, clip_id: u64) ?*const clip_mod.AnimationClip {
        return self.clips.getPtr(clip_id);
    }

    pub fn removeClip(self: *AnimationService, clip_id: u64) bool {
        if (self.clips.fetchRemove(clip_id)) |kv| {
            var c = kv.value;
            c.deinit();
            return true;
        }
        return false;
    }
};

fn advanceClock(ctx: *engine.SystemContext, clock: player_mod.AnimationClock, dt: f32) !void {
    const svc = ctx.resources.get(AnimationService) orelse return;
    if (!std.math.isFinite(dt) or dt <= 0.0) return;

    var q = try ctx.query(.{ .write = .{player_mod.AnimationPlayer} });
    defer q.deinit();
    while (q.next()) |row| {
        const player = row.write(player_mod.AnimationPlayer);
        if (player.clock != clock) continue;

        for (player.active[0..player.active_count]) |*act| {
            if (act.paused or act.completed or act.speed == 0.0) continue;
            const c = svc.getClip(act.clip_id) orelse continue;
            if (c.duration_s <= 0.0) {
                if (act.mode == .once) act.completed = true;
                continue;
            }
            const prev_t = act.seek_time;
            act.last_seek_time = prev_t;
            var next_t = prev_t + dt * act.speed;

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
                        var rem = next_t - c.duration_s;
                        while (rem >= c.duration_s) : (rem -= c.duration_s) {
                            try emitCrossedEvents(ctx, row.entity, act.clip_id, c, 0.0, c.duration_s, act.weight);
                        }
                        next_t = rem;
                        try emitCrossedEvents(ctx, row.entity, act.clip_id, c, 0.0, next_t, act.weight);
                    } else if (act.speed < 0.0 and next_t < 0.0) {
                        try emitCrossedEvents(ctx, row.entity, act.clip_id, c, prev_t, 0.0, act.weight);
                        var rem = -next_t;
                        while (rem >= c.duration_s) : (rem -= c.duration_s) {
                            try emitCrossedEvents(ctx, row.entity, act.clip_id, c, c.duration_s, 0.0, act.weight);
                        }
                        next_t = c.duration_s - rem;
                        try emitCrossedEvents(ctx, row.entity, act.clip_id, c, c.duration_s, next_t, act.weight);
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
        if (player.clock != clock or player.active_count == 0) continue;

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
