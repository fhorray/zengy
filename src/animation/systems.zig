//! Animation service, public system sets, playback advancement, and ECS target application.

const std = @import("std");
const engine = @import("engine");
const scene = @import("scene");
const LocalTransform3D = scene.incremental.LocalTransform3D;
const clip_mod = @import("clip.zig");
const player_mod = @import("player.zig");
const pose_mod = @import("pose.zig");
const state_machine_mod = @import("state_machine.zig");
const assets_mod = @import("assets.zig");
const root_motion_mod = @import("root_motion.zig");
const parameters_mod = @import("parameters.zig");
const blend_space_mod = @import("blend_space.zig");

pub const SetAdvance = engine.scheduler.SystemSet("animation.advance");
pub const SetApply = engine.scheduler.SystemSet("animation.apply");

/// Event payload posted to `EventBus` under `"animation.event"` when a clip event is crossed.
pub const AnimationEventPayload = struct {
    player: engine.EntityHandle,
    clip_id: u64,
    time_s: f32,
    weight: f32,
};

/// Host-facing animation registry (`engine.animation/1`) owning registered `AnimationClip`s,
/// `AnimationControllerAsset`s, and per-entity `AnimatorRuntime` evaluation state.
pub const AnimationService = struct {
    const ClipEntry = struct {
        clip: clip_mod.AnimationClip,
        ref_count: u32 = 1,
    };

    const ControllerEntry = struct {
        arena: *std.heap.ArenaAllocator,
        asset: assets_mod.AnimationControllerAsset,
        ref_count: u32 = 1,
    };

    pub const AnimatorRuntime = struct {
        pose_buffer: pose_mod.PoseBuffer,
        layer_pose: pose_mod.PoseBuffer,
        from_pose: pose_mod.PoseBuffer,
        to_pose: pose_mod.PoseBuffer,
        blend_pose_a: pose_mod.PoseBuffer,
        blend_pose_b: pose_mod.PoseBuffer,
        initialized_controller_id: u64 = 0,
        root_extractors: [assets_mod.Animator.MAX_LAYERS]root_motion_mod.RootMotionExtractor = @splat(.{}),

        pub fn init(allocator: std.mem.Allocator) AnimatorRuntime {
            return .{
                .pose_buffer = .{ .allocator = allocator },
                .layer_pose = .{ .allocator = allocator },
                .from_pose = .{ .allocator = allocator },
                .to_pose = .{ .allocator = allocator },
                .blend_pose_a = .{ .allocator = allocator },
                .blend_pose_b = .{ .allocator = allocator },
            };
        }

        pub fn deinit(self: *AnimatorRuntime) void {
            self.pose_buffer.deinit();
            self.layer_pose.deinit();
            self.from_pose.deinit();
            self.to_pose.deinit();
            self.blend_pose_a.deinit();
            self.blend_pose_b.deinit();
        }

        pub fn ensureBoneCount(self: *AnimatorRuntime, count: usize) !void {
            try self.pose_buffer.resize(count);
            try self.layer_pose.resize(count);
            try self.from_pose.resize(count);
            try self.to_pose.resize(count);
            try self.blend_pose_a.resize(count);
            try self.blend_pose_b.resize(count);
        }
    };

    allocator: std.mem.Allocator,
    clips: std.AutoHashMapUnmanaged(u64, ClipEntry) = .empty,
    next_clip_id: u64 = 1,
    controllers: std.AutoHashMapUnmanaged(u64, ControllerEntry) = .empty,
    next_controller_id: u64 = 1,
    animator_runtimes: std.AutoHashMapUnmanaged(u64, AnimatorRuntime) = .empty,

    pub fn init(allocator: std.mem.Allocator) AnimationService {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *AnimationService) void {
        var it = self.clips.valueIterator();
        while (it.next()) |e| e.clip.deinit();
        self.clips.deinit(self.allocator);

        var cit = self.controllers.valueIterator();
        while (cit.next()) |ce| {
            ce.arena.deinit();
            self.allocator.destroy(ce.arena);
        }
        self.controllers.deinit(self.allocator);

        var rit = self.animator_runtimes.valueIterator();
        while (rit.next()) |rt| rt.deinit();
        self.animator_runtimes.deinit(self.allocator);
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

    /// Adds a named gameplay event to a registered clip.
    pub fn addClipEvent(self: *AnimationService, clip_id: u64, event: clip_mod.ClipEvent) !void {
        const entry = self.clips.getPtr(clip_id) orelse return error.InvalidClip;
        try entry.clip.addEvent(event);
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

    /// Deep-clones `asset` into an owned arena with `ref_count = 1` and returns its `controller_id`.
    pub fn registerController(self: *AnimationService, asset: assets_mod.AnimationControllerAsset) !u64 {
        const arena = try self.allocator.create(std.heap.ArenaAllocator);
        errdefer self.allocator.destroy(arena);
        arena.* = std.heap.ArenaAllocator.init(self.allocator);
        errdefer arena.deinit();

        const a = arena.allocator();
        const cloned_params = try a.alloc(parameters_mod.ParameterDef, asset.parameters.len);
        for (asset.parameters, 0..) |p, i| {
            cloned_params[i] = .{
                .id = p.id,
                .name = try a.dupe(u8, p.name),
                .default_value = p.default_value,
            };
        }

        const cloned_sms = try a.alloc(state_machine_mod.AnimationStateMachine, asset.state_machines.len);
        for (asset.state_machines, 0..) |sm, i| {
            const states = try a.alloc(state_machine_mod.AnimationState, sm.states.len);
            for (sm.states, 0..) |st, si| {
                states[si] = .{
                    .id = st.id,
                    .name = try a.dupe(u8, st.name),
                    .kind = st.kind,
                    .looping = st.looping,
                    .speed = st.speed,
                };
            }
            const transitions = try a.alloc(state_machine_mod.StateTransition, sm.transitions.len);
            for (sm.transitions, 0..) |tr, ti| {
                transitions[ti] = .{
                    .from_state = tr.from_state,
                    .to_state = tr.to_state,
                    .any_state = tr.any_state,
                    .priority = tr.priority,
                    .exit_time = tr.exit_time,
                    .duration_s = tr.duration_s,
                    .can_interrupt = tr.can_interrupt,
                    .conditions = try a.dupe(state_machine_mod.TransitionCondition, tr.conditions),
                };
            }
            cloned_sms[i] = .{
                .states = states,
                .transitions = transitions,
                .initial_state_id = sm.initial_state_id,
            };
        }

        const cloned_bs1 = try a.alloc(blend_space_mod.BlendSpace1D, asset.blend_spaces_1d.len);
        for (asset.blend_spaces_1d, 0..) |bs, i| {
            cloned_bs1[i] = .{
                .id = bs.id,
                .name = try a.dupe(u8, bs.name),
                .param_x_id = bs.param_x_id,
                .samples = try a.dupe(blend_space_mod.Sample1D, bs.samples),
            };
        }

        const cloned_bs2 = try a.alloc(blend_space_mod.BlendSpace2D, asset.blend_spaces_2d.len);
        for (asset.blend_spaces_2d, 0..) |bs, i| {
            cloned_bs2[i] = .{
                .id = bs.id,
                .name = try a.dupe(u8, bs.name),
                .param_x_id = bs.param_x_id,
                .param_y_id = bs.param_y_id,
                .samples = try a.dupe(blend_space_mod.Sample2D, bs.samples),
            };
        }

        const id = self.next_controller_id;
        self.next_controller_id += 1;
        try self.controllers.put(self.allocator, id, .{
            .arena = arena,
            .asset = .{
                .name = try a.dupe(u8, asset.name),
                .version = asset.version,
                .parameters = cloned_params,
                .state_machines = cloned_sms,
                .blend_spaces_1d = cloned_bs1,
                .blend_spaces_2d = cloned_bs2,
            },
            .ref_count = 1,
        });
        return id;
    }

    /// Returns the registered `AnimationControllerAsset` for `id`, or `null` if not found.
    pub fn getController(self: *const AnimationService, id: u64) ?*const assets_mod.AnimationControllerAsset {
        if (self.controllers.getPtr(id)) |ce| return &ce.asset;
        return null;
    }

    /// Increments the reference count for `id`. Returns `false` if not found.
    pub fn retainController(self: *AnimationService, id: u64) bool {
        if (self.controllers.getPtr(id)) |ce| {
            ce.ref_count += 1;
            return true;
        }
        return false;
    }

    /// Decrements the reference count for `id`, destroying the controller when it reaches `0`.
    pub fn releaseController(self: *AnimationService, id: u64) bool {
        if (self.controllers.getPtr(id)) |ce| {
            if (ce.ref_count > 1) {
                ce.ref_count -= 1;
                return false;
            }
        } else {
            return false;
        }
        if (self.controllers.fetchRemove(id)) |kv| {
            kv.value.arena.deinit();
            self.allocator.destroy(kv.value.arena);
            return true;
        }
        return false;
    }

    /// Releases one reference to `id` (respecting `ref_count`).
    pub fn removeController(self: *AnimationService, id: u64) bool {
        return self.releaseController(id);
    }

    pub fn getOrCreateAnimatorRuntime(self: *AnimationService, entity: engine.EntityHandle) !*AnimatorRuntime {
        const key: u64 = @bitCast(entity);
        const gop = try self.animator_runtimes.getOrPut(self.allocator, key);
        if (!gop.found_existing) {
            gop.value_ptr.* = AnimatorRuntime.init(self.allocator);
        }
        return gop.value_ptr;
    }

    pub fn getAnimatorPose(self: *const AnimationService, entity: engine.EntityHandle) ?*const pose_mod.PoseBuffer {
        const key: u64 = @bitCast(entity);
        if (self.animator_runtimes.getPtr(key)) |rt| return &rt.pose_buffer;
        return null;
    }

    pub fn removeAnimatorRuntime(self: *AnimationService, entity: engine.EntityHandle) void {
        const key: u64 = @bitCast(entity);
        if (self.animator_runtimes.fetchRemove(key)) |kv| {
            var rt = kv.value;
            rt.deinit();
        }
    }
};

/// Registers an `AssetLoaderVTable` for `.animctrl` controller assets with `AssetsMod.AssetService`
/// without introducing a compile-time dependency from `animation` on `assets`.
pub fn registerWithAssetService(
    comptime AssetsMod: type,
    asset_svc: *AssetsMod.AssetService,
    anim_svc: *AnimationService,
    owner_id: u64,
) !void {
    const Helper = struct {
        const vtable: AssetsMod.AssetLoaderVTable = .{
            .load = loadFn,
        };

        fn loadFn(load_ctx: *AssetsMod.AssetLoadContext, source: []const u8) anyerror!void {
            _ = load_ctx;
            _ = source;
        }
    };
    try asset_svc.registerLoader(.{
        .id = "official.animation.controller",
        .extension = ".animctrl",
        .priority = 100,
        .owner_id = owner_id,
        .vtable = &Helper.vtable,
        .context = anim_svc,
    });
}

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

const TargetRestEntry = struct {
    target_id: clip_mod.TargetId,
    rest_pose: pose_mod.BonePose,
};

fn wrapClipTime(c: *const clip_mod.AnimationClip, time_s: f32, looping: bool) f32 {
    if (!std.math.isFinite(c.duration_s) or c.duration_s <= 0.0) return 0.0;
    if (!std.math.isFinite(time_s)) return 0.0;
    if (looping) {
        var t = @mod(time_s, c.duration_s);
        if (t < 0.0) t += c.duration_s;
        return t;
    }
    return std.math.clamp(time_s, 0.0, c.duration_s);
}

fn sampleClipIntoPose(
    svc: *const AnimationService,
    clip_id: u64,
    time_s: f32,
    looping: bool,
    out_pose: *pose_mod.PoseBuffer,
) void {
    out_pose.resetToRest();
    const c = svc.getClip(clip_id) orelse return;
    const t = wrapClipTime(c, time_s, looping);
    for (0..out_pose.bone_count) |b| {
        const tid = out_pose.target_ids[b];
        const s = c.sampleTarget(tid, t);
        if (!s.has_translation and !s.has_rotation and !s.has_scale) continue;
        var bp = out_pose.rest_poses[b];
        if (s.has_translation) bp.translation = s.translation;
        if (s.has_rotation) bp.rotation = s.rotation;
        if (s.has_scale) bp.scale = s.scale;
        out_pose.setPose(b, bp);
    }
}

fn findBlendSpace1D(controller: *const assets_mod.AnimationControllerAsset, id: u32) ?*const blend_space_mod.BlendSpace1D {
    for (controller.blend_spaces_1d) |*bs| {
        if (bs.id == id) return bs;
    }
    return null;
}

fn findBlendSpace2D(controller: *const assets_mod.AnimationControllerAsset, id: u32) ?*const blend_space_mod.BlendSpace2D {
    for (controller.blend_spaces_2d) |*bs| {
        if (bs.id == id) return bs;
    }
    return null;
}

fn sampleStateIntoPose(
    svc: *const AnimationService,
    controller: *const assets_mod.AnimationControllerAsset,
    sm: *const state_machine_mod.AnimationStateMachine,
    params: *const parameters_mod.ParameterSet,
    state_id: u32,
    state_time: f32,
    out_pose: *pose_mod.PoseBuffer,
    scratch: *pose_mod.PoseBuffer,
) void {
    out_pose.resetToRest();
    const st = sm.findState(state_id) orelse return;
    switch (st.kind) {
        .clip => |cid| {
            sampleClipIntoPose(svc, cid, state_time, st.looping, out_pose);
        },
        .blend_space_1d => |bs_id| {
            const bs = findBlendSpace1D(controller, bs_id) orelse return;
            const axis_val: f32 = if (bs.param_x_id != 0) (params.getFloat(bs.param_x_id) orelse 0.0) else 0.0;
            const res = bs.evaluate(axis_val);
            if (!res.valid) return;
            sampleClipIntoPose(svc, res.clip_a, state_time, st.looping, out_pose);
            if (res.clip_b != res.clip_a and res.weight > 0.0) {
                sampleClipIntoPose(svc, res.clip_b, state_time, st.looping, scratch);
                out_pose.blendWith(scratch, res.weight);
            }
        },
        .blend_space_2d => |bs_id| {
            const bs = findBlendSpace2D(controller, bs_id) orelse return;
            const vx: f32 = if (bs.param_x_id != 0) (params.getFloat(bs.param_x_id) orelse 0.0) else 0.0;
            const vy: f32 = if (bs.param_y_id != 0) (params.getFloat(bs.param_y_id) orelse 0.0) else 0.0;
            const res = bs.evaluate(vx, vy);
            if (res.count == 0) return;
            sampleClipIntoPose(svc, res.clips[0].clip_id, state_time, st.looping, out_pose);
            var running_w: f32 = res.clips[0].weight;
            for (1..res.count) |k| {
                const wc = res.clips[k];
                if (wc.weight <= 0.0) continue;
                sampleClipIntoPose(svc, wc.clip_id, state_time, st.looping, scratch);
                const next_total = running_w + wc.weight;
                if (next_total > 0.0) {
                    out_pose.blendWith(scratch, wc.weight / next_total);
                }
                running_w = next_total;
            }
        },
    }
}

fn evaluateRuntimePose(
    svc: *const AnimationService,
    controller: *const assets_mod.AnimationControllerAsset,
    sm: *const state_machine_mod.AnimationStateMachine,
    sm_rt: *const state_machine_mod.StateMachineRuntime,
    params: *const parameters_mod.ParameterSet,
    out_pose: *pose_mod.PoseBuffer,
    from_pose: *pose_mod.PoseBuffer,
    to_pose: *pose_mod.PoseBuffer,
    scratch: *pose_mod.PoseBuffer,
) !void {
    sampleStateIntoPose(svc, controller, sm, params, sm_rt.current_state, sm_rt.state_time, to_pose, scratch);
    if (sm_rt.active_transition != null) {
        if (sm_rt.interrupted_pose) |*ip| {
            try from_pose.copyFrom(ip);
        } else if (sm_rt.prev_state) |ps| {
            sampleStateIntoPose(svc, controller, sm, params, ps, sm_rt.exit_pose_time, from_pose, scratch);
        } else {
            try from_pose.copyFrom(to_pose);
        }
        const alpha = sm_rt.transitionAlpha();
        from_pose.blendWith(to_pose, alpha);
        try out_pose.copyFrom(from_pose);
    } else {
        try out_pose.copyFrom(to_pose);
    }
}

fn emitStateClipEvents(
    ctx: *engine.SystemContext,
    svc: *const AnimationService,
    controller: *const assets_mod.AnimationControllerAsset,
    sm: *const state_machine_mod.AnimationStateMachine,
    params: *const parameters_mod.ParameterSet,
    entity: engine.EntityHandle,
    state_id: u32,
    t_prev_raw: f32,
    t_curr_raw: f32,
    weight: f32,
) !void {
    const st = sm.findState(state_id) orelse return;
    if (t_curr_raw <= t_prev_raw) return;
    const cid: u64 = switch (st.kind) {
        .clip => |c| c,
        .blend_space_1d => |bs_id| blk: {
            const bs = findBlendSpace1D(controller, bs_id) orelse return;
            const val = if (bs.param_x_id != 0) (params.getFloat(bs.param_x_id) orelse 0.0) else 0.0;
            const res = bs.evaluate(val);
            if (!res.valid) return;
            break :blk if (res.weight >= 0.5) res.clip_b else res.clip_a;
        },
        .blend_space_2d => |bs_id| blk: {
            const bs = findBlendSpace2D(controller, bs_id) orelse return;
            const vx = if (bs.param_x_id != 0) (params.getFloat(bs.param_x_id) orelse 0.0) else 0.0;
            const vy = if (bs.param_y_id != 0) (params.getFloat(bs.param_y_id) orelse 0.0) else 0.0;
            const res = bs.evaluate(vx, vy);
            if (res.count == 0) return;
            break :blk res.clips[0].clip_id;
        },
    };
    const c = svc.getClip(cid) orelse return;
    if (!std.math.isFinite(c.duration_s) or c.duration_s <= 0.0 or c.events.items.len == 0) return;

    if (st.looping) {
        const prev_loop: i64 = @intFromFloat(@floor(t_prev_raw / c.duration_s));
        const curr_loop: i64 = @intFromFloat(@floor(t_curr_raw / c.duration_s));
        const t0 = wrapClipTime(c, t_prev_raw, true);
        const t1 = wrapClipTime(c, t_curr_raw, true);
        if (curr_loop == prev_loop) {
            try emitCrossedEvents(ctx, entity, cid, c, t0, t1, weight);
        } else {
            try emitCrossedEvents(ctx, entity, cid, c, t0, c.duration_s, weight);
            const full: usize = @intCast(@min(@max(curr_loop - prev_loop - 1, 0), 16));
            for (0..full) |_| {
                try emitCrossedEvents(ctx, entity, cid, c, 0.0, c.duration_s, weight);
            }
            try emitCrossedEvents(ctx, entity, cid, c, 0.0, t1, weight);
        }
    } else {
        const t0 = std.math.clamp(t_prev_raw, 0.0, c.duration_s);
        const t1 = std.math.clamp(t_curr_raw, 0.0, c.duration_s);
        if (t1 > t0) {
            try emitCrossedEvents(ctx, entity, cid, c, t0, t1, weight);
        }
    }
}

fn syncRuntimeBones(
    rt: *AnimationService.AnimatorRuntime,
    targets: []const TargetRestEntry,
) !void {
    if (targets.len == 0) return;
    if (rt.pose_buffer.bone_count != targets.len) {
        try rt.ensureBoneCount(targets.len);
        for (targets, 0..) |entry, idx| {
            rt.pose_buffer.setTargetId(idx, entry.target_id);
            rt.pose_buffer.setRestPose(idx, entry.rest_pose);
            rt.layer_pose.setTargetId(idx, entry.target_id);
            rt.layer_pose.setRestPose(idx, entry.rest_pose);
            rt.from_pose.setTargetId(idx, entry.target_id);
            rt.from_pose.setRestPose(idx, entry.rest_pose);
            rt.to_pose.setTargetId(idx, entry.target_id);
            rt.to_pose.setRestPose(idx, entry.rest_pose);
            rt.blend_pose_a.setTargetId(idx, entry.target_id);
            rt.blend_pose_a.setRestPose(idx, entry.rest_pose);
            rt.blend_pose_b.setTargetId(idx, entry.target_id);
            rt.blend_pose_b.setRestPose(idx, entry.rest_pose);
        }
    } else {
        // Ensure target IDs match if targets were reordered, without clobbering existing rest poses.
        for (targets, 0..) |entry, idx| {
            if (rt.pose_buffer.target_ids[idx] != entry.target_id) {
                rt.pose_buffer.setTargetId(idx, entry.target_id);
                rt.pose_buffer.setRestPose(idx, entry.rest_pose);
                rt.layer_pose.setTargetId(idx, entry.target_id);
                rt.layer_pose.setRestPose(idx, entry.rest_pose);
                rt.from_pose.setTargetId(idx, entry.target_id);
                rt.from_pose.setRestPose(idx, entry.rest_pose);
                rt.to_pose.setTargetId(idx, entry.target_id);
                rt.to_pose.setRestPose(idx, entry.rest_pose);
                rt.blend_pose_a.setTargetId(idx, entry.target_id);
                rt.blend_pose_a.setRestPose(idx, entry.rest_pose);
                rt.blend_pose_b.setTargetId(idx, entry.target_id);
                rt.blend_pose_b.setRestPose(idx, entry.rest_pose);
            }
        }
    }
}

/// Advances all `Animator` ECS components: steps per-layer state machines, handles transition
/// interruption composite pose snapshotting, samples clips and blend spaces, composes
/// `.override` and `.additive` layers with masks, extracts root motion, and emits clip events.
pub fn animatorAdvanceSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(AnimationService) orelse return;

    // Clean up runtimes for removed or despawned Animator entities.
    var rem = ctx.removedSince(assets_mod.Animator);
    while (rem.next()) |entity| {
        svc.removeAnimatorRuntime(entity);
    }

    // Gather AnimationTarget rest poses grouped by their owning Animator entity.
    var target_map: std.AutoHashMapUnmanaged(u64, std.ArrayList(TargetRestEntry)) = .empty;
    defer {
        var mit = target_map.valueIterator();
        while (mit.next()) |list| list.deinit(svc.allocator);
        target_map.deinit(svc.allocator);
    }
    {
        var tq = try ctx.query(.{
            .read = .{player_mod.AnimationTarget},
            .optional = .{LocalTransform3D},
        });
        defer tq.deinit();
        while (tq.next()) |trow| {
            const target = trow.read(player_mod.AnimationTarget);
            const owner_key: u64 = @bitCast(target.player);
            const gop = try target_map.getOrPut(svc.allocator, owner_key);
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            const rest: pose_mod.BonePose = if (ctx.world.getConst(trow.entity, LocalTransform3D)) |lxf|
                .{
                    .translation = lxf.translation,
                    .rotation = lxf.rotation,
                    .scale = lxf.scale,
                }
            else
                pose_mod.BonePose.identity;
            try gop.value_ptr.append(svc.allocator, .{
                .target_id = target.id,
                .rest_pose = rest,
            });
        }
    }

    const dt = if (std.math.isFinite(ctx.dt) and ctx.dt >= 0.0) ctx.dt else 0.0;

    var q = try ctx.query(.{
        .write = .{assets_mod.Animator},
    });
    defer q.deinit();

    while (q.next()) |row| {
        const anim = row.write(assets_mod.Animator);
        if (!anim.enabled) continue;
        const controller = svc.getController(anim.controller_id) orelse continue;
        const rt = try svc.getOrCreateAnimatorRuntime(row.entity);

        const entity_key: u64 = @bitCast(row.entity);
        if (target_map.get(entity_key)) |list| {
            try syncRuntimeBones(rt, list.items);
        }

        if (rt.initialized_controller_id != anim.controller_id) {
            for (controller.parameters) |pdef| {
                if (anim.params.getValue(pdef.id) == null) {
                    anim.params.register(pdef) catch {};
                }
            }
            if (anim.layer_count == 0) {
                anim.layer_count = @min(controller.state_machines.len, assets_mod.Animator.MAX_LAYERS);
                for (0..anim.layer_count) |li| {
                    anim.layers[li].state_machine = state_machine_mod.StateMachineRuntime.init(&controller.state_machines[li]);
                }
            }
            rt.initialized_controller_id = anim.controller_id;
        }

        rt.pose_buffer.resetToRest();
        anim.root_motion = root_motion_mod.RootMotionDelta.zero;

        const layer_count = @min(anim.layer_count, controller.state_machines.len);
        for (0..layer_count) |li| {
            const layer = &anim.layers[li];
            const sm = &controller.state_machines[li];
            const sm_rt = &layer.state_machine;

            const was_in_transition = (sm_rt.active_transition != null);
            const prev_state_id = sm_rt.current_state;
            const prev_state_time = sm_rt.state_time;

            if (was_in_transition) {
                try evaluateRuntimePose(
                    svc,
                    controller,
                    sm,
                    sm_rt,
                    &anim.params,
                    &rt.blend_pose_a,
                    &rt.from_pose,
                    &rt.to_pose,
                    &rt.blend_pose_b,
                );
            }

            sm_rt.step(sm, &anim.params, dt);

            if (was_in_transition and sm_rt.active_transition != null and
                sm_rt.prev_state == prev_state_id and sm_rt.interrupted_blend_alpha > 0.0)
            {
                try sm_rt.snapshotInterruptedPose(svc.allocator, &rt.blend_pose_a);
            }

            if (sm_rt.current_state != prev_state_id) {
                rt.root_extractors[li].reset();
            }

            // Emit clip events for the active state (and outgoing state during crossfades).
            const ev_t0 = if (sm_rt.current_state == prev_state_id) prev_state_time else 0.0;
            const alpha = sm_rt.transitionAlpha();
            try emitStateClipEvents(ctx, svc, controller, sm, &anim.params, row.entity, sm_rt.current_state, ev_t0, sm_rt.state_time, alpha);
            if (sm_rt.active_transition != null) {
                if (sm_rt.prev_state) |ps| {
                    const prev_exit_end = sm_rt.exit_pose_time + dt;
                    try emitStateClipEvents(ctx, svc, controller, sm, &anim.params, row.entity, ps, sm_rt.exit_pose_time, prev_exit_end, 1.0 - alpha);
                }
            }

            try evaluateRuntimePose(
                svc,
                controller,
                sm,
                sm_rt,
                &anim.params,
                &rt.layer_pose,
                &rt.from_pose,
                &rt.to_pose,
                &rt.blend_pose_b,
            );

            // Root motion extraction on layer 0.
            if (li == 0 and anim.root_bone_target != 0) {
                if (rt.layer_pose.findBoneByTargetId(anim.root_bone_target)) |root_idx| {
                    const curr_root = rt.layer_pose.getPose(root_idx);
                    var clip_start = rt.layer_pose.rest_poses[root_idx];
                    var clip_end = rt.layer_pose.rest_poses[root_idx];
                    var dur: f32 = 0.0;
                    if (sm.findState(sm_rt.current_state)) |st| {
                        if (st.kind == .clip) {
                            if (svc.getClip(st.kind.clip)) |c| {
                                dur = c.duration_s;
                                const s0 = c.sampleTarget(anim.root_bone_target, 0.0);
                                const s1 = c.sampleTarget(anim.root_bone_target, c.duration_s);
                                if (s0.has_translation) clip_start.translation = s0.translation;
                                if (s0.has_rotation) clip_start.rotation = s0.rotation;
                                if (s1.has_translation) clip_end.translation = s1.translation;
                                if (s1.has_rotation) clip_end.rotation = s1.rotation;
                            }
                        }
                    }
                    anim.root_motion = rt.root_extractors[0].extractWithTime(
                        prev_state_time,
                        sm_rt.state_time,
                        dur,
                        curr_root,
                        clip_start,
                        clip_end,
                    );
                    root_motion_mod.RootMotionExtractor.zeroVisualRoot(
                        &rt.layer_pose.poses[root_idx],
                        rt.layer_pose.rest_poses[root_idx],
                    );
                }
            }

            // Compose layer onto rt.pose_buffer.
            const lw = if (std.math.isFinite(layer.weight)) std.math.clamp(layer.weight, 0.0, 1.0) else 0.0;
            if (lw <= 0.0 and li > 0) continue;
            for (0..rt.pose_buffer.bone_count) |b| {
                if (layer.mask) |*m| {
                    if (!m.allows(rt.pose_buffer.target_ids[b])) continue;
                }
                const lp = rt.layer_pose.getPose(b);
                if (li == 0) {
                    if (lw >= 1.0) {
                        rt.pose_buffer.setPose(b, lp);
                    } else if (lw > 0.0) {
                        rt.pose_buffer.setPose(b, pose_mod.blendPose(rt.pose_buffer.rest_poses[b], lp, lw));
                    }
                } else {
                    const base_p = rt.pose_buffer.getPose(b);
                    switch (layer.blend_mode) {
                        .override => {
                            rt.pose_buffer.setPose(b, pose_mod.blendPose(base_p, lp, lw));
                        },
                        .additive => {
                            rt.pose_buffer.setPose(b, pose_mod.addPose(base_p, lp, rt.pose_buffer.rest_poses[b], lw));
                        },
                    }
                }
            }
        }
    }
}

/// Applies evaluated `Animator` `PoseBuffer`s onto `AnimationTarget` entities' `LocalTransform3D`.
pub fn animatorApplySystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(AnimationService) orelse return;

    var q = try ctx.query(.{
        .read = .{player_mod.AnimationTarget},
        .write = .{LocalTransform3D},
    });
    defer q.deinit();

    while (q.next()) |row| {
        const target = row.read(player_mod.AnimationTarget);
        const pose_buf = svc.getAnimatorPose(target.player) orelse continue;
        const bone_idx = pose_buf.findBoneByTargetId(target.id) orelse continue;
        const bp = pose_buf.getPose(bone_idx);
        const lxf = row.write(LocalTransform3D);
        lxf.translation = bp.translation;
        lxf.rotation = bp.rotation;
        lxf.scale = bp.scale;
    }
}
