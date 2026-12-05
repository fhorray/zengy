const std = @import("std");
const engine = @import("engine");
const scene = @import("scene");
const animation = @import("animation");

test "ParameterSet set/get/findByName/reset and trigger consumption" {
    const defs = [_]animation.ParameterDef{
        .{ .id = 1, .name = "speed", .default_value = .{ .float = 0.0 } },
        .{ .id = 2, .name = "grounded", .default_value = .{ .bool_ = true } },
        .{ .id = 3, .name = "combo", .default_value = .{ .int = 0 } },
        .{ .id = 4, .name = "jump", .default_value = .{ .trigger = false } },
    };

    var params = try animation.ParameterSet.initFromDefs(&defs);
    try std.testing.expectEqual(@as(?u32, 1), params.findByName("speed"));
    try std.testing.expectEqual(@as(?u32, 4), params.findByName("jump"));
    try std.testing.expectEqual(@as(?u32, null), params.findByName("missing"));

    try std.testing.expect(params.setFloat(1, 3.5));
    try std.testing.expect(!params.setBool(1, true)); // type mismatch
    try std.testing.expectApproxEqAbs(@as(f32, 3.5), params.getFloat(1).?, 1e-6);

    try std.testing.expect(params.setBool(2, false));
    try std.testing.expectEqual(@as(?bool, false), params.getBool(2));

    try std.testing.expect(params.setInt(3, 2));
    try std.testing.expectEqual(@as(?i32, 2), params.getInt(3));

    try std.testing.expect(!params.consumeTrigger(4));
    try std.testing.expect(params.setTrigger(4));
    try std.testing.expect(params.isTriggered(4));
    try std.testing.expect(params.consumeTrigger(4));
    try std.testing.expect(!params.isTriggered(4));

    params.reset();
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), params.getFloat(1).?, 1e-6);
    try std.testing.expectEqual(@as(?bool, true), params.getBool(2));
    try std.testing.expectEqual(@as(?i32, 0), params.getInt(3));
}

test "PoseBuffer, slerpShortestPath, blendPose, and relative addPose" {
    // Opposite-hemisphere equivalent quaternions should take shortest path (near identity, not 180 deg).
    const q_a = [4]f32{ 0.0, 0.0, 0.0, 1.0 };
    const q_b = [4]f32{ 0.0, 0.0, 0.0, -1.0 };
    const mid = animation.slerpShortestPath(q_a, q_b, 0.5);
    const len = @sqrt(mid[0] * mid[0] + mid[1] * mid[1] + mid[2] * mid[2] + mid[3] * mid[3]);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), len, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), @abs(mid[3]), 1e-5);

    const a = animation.BonePose{
        .translation = .{ 0.0, 0.0, 0.0 },
        .rotation = .{ 0.0, 0.0, 0.0, 1.0 },
        .scale = .{ 1.0, 1.0, 1.0 },
    };
    const b = animation.BonePose{
        .translation = .{ 2.0, 4.0, 6.0 },
        .rotation = .{ 0.0, 0.0, 0.0, 1.0 },
        .scale = .{ 3.0, 3.0, 3.0 },
    };
    const blended = animation.blendPose(a, b, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), blended.translation[0], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), blended.translation[1], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), blended.scale[0], 1e-5);

    // Additive pose identical to ref_pose must produce no change on base.
    const ref_pose = animation.BonePose{
        .translation = .{ 1.0, 2.0, 3.0 },
        .rotation = .{ 0.0, @sin(std.math.pi * 0.25), 0.0, @cos(std.math.pi * 0.25) },
        .scale = .{ 1.0, 1.0, 1.0 },
    };
    const no_op = animation.addPose(b, ref_pose, ref_pose, 1.0);
    try std.testing.expectApproxEqAbs(b.translation[0], no_op.translation[0], 1e-5);
    try std.testing.expectApproxEqAbs(b.rotation[3], no_op.rotation[3], 1e-5);

    // PoseBuffer rest fallback.
    var buf = animation.PoseBuffer.init(4);
    buf.setRestPose(1, ref_pose);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), buf.getPose(1).translation[0], 1e-5);
    buf.setPose(1, b);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), buf.getPose(1).translation[0], 1e-5);
    buf.resetToRest();
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), buf.getPose(1).translation[0], 1e-5);
}

test "BlendSpace1D edge clamping, interpolation, and duplicate positions" {
    const samples = [_]animation.Sample1D{
        .{ .position = 0.0, .clip_id = 10 },
        .{ .position = 1.0, .clip_id = 20 },
        .{ .position = 1.0, .clip_id = 25 },
        .{ .position = 3.0, .clip_id = 30 },
    };
    const bs = animation.BlendSpace1D{ .id = 1, .name = "locomotion", .samples = &samples };

    const low = bs.evaluate(-5.0);
    try std.testing.expect(low.valid);
    try std.testing.expectEqual(@as(u64, 10), low.clip_a);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), low.weight, 1e-6);

    const mid = bs.evaluate(0.25);
    try std.testing.expectEqual(@as(u64, 10), mid.clip_a);
    try std.testing.expectEqual(@as(u64, 20), mid.clip_b);
    try std.testing.expectApproxEqAbs(@as(f32, 0.25), mid.weight, 1e-6);

    const dup = bs.evaluate(1.0);
    try std.testing.expect(dup.valid);
    try std.testing.expect(std.math.isFinite(dup.weight));

    const high = bs.evaluate(10.0);
    try std.testing.expectEqual(@as(u64, 30), high.clip_a);
}

test "BlendSpace2D exact hit, normalized weights, and degenerate collinear layout" {
    const samples = [_]animation.Sample2D{
        .{ .x = 0.0, .y = 0.0, .clip_id = 1 },
        .{ .x = 1.0, .y = 0.0, .clip_id = 2 },
        .{ .x = 0.0, .y = 1.0, .clip_id = 3 },
        .{ .x = 1.0, .y = 1.0, .clip_id = 4 },
    };
    const bs = animation.BlendSpace2D{ .id = 2, .name = "strafe", .samples = &samples };

    const exact = bs.evaluate(1.0, 0.0);
    try std.testing.expectEqual(@as(usize, 1), exact.count);
    try std.testing.expectEqual(@as(u64, 2), exact.clips[0].clip_id);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), exact.clips[0].weight, 1e-6);

    const center = bs.evaluate(0.5, 0.5);
    try std.testing.expectEqual(@as(usize, 4), center.count);
    var sum: f32 = 0.0;
    for (center.clips[0..center.count]) |c| sum += c.weight;
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), sum, 1e-5);

    // Degenerate collinear samples.
    const col_samples = [_]animation.Sample2D{
        .{ .x = 0.0, .y = 0.0, .clip_id = 10 },
        .{ .x = 1.0, .y = 0.0, .clip_id = 11 },
        .{ .x = 2.0, .y = 0.0, .clip_id = 12 },
    };
    const col_bs = animation.BlendSpace2D{ .id = 3, .name = "collinear", .samples = &col_samples };
    const col_res = col_bs.evaluate(0.5, 0.0);
    try std.testing.expect(col_res.count > 0);
    var col_sum: f32 = 0.0;
    for (col_res.clips[0..col_res.count]) |c| {
        try std.testing.expect(std.math.isFinite(c.weight));
        col_sum += c.weight;
    }
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), col_sum, 1e-5);
}

test "StateMachineRuntime priority, exit_time, selective trigger consumption, and interruption" {
    const states = [_]animation.AnimationState{
        .{ .id = 1, .name = "idle", .kind = .{ .clip = 100 } },
        .{ .id = 2, .name = "walk", .kind = .{ .clip = 101 } },
        .{ .id = 3, .name = "jump", .kind = .{ .clip = 102 }, .looping = false },
        .{ .id = 4, .name = "hurt", .kind = .{ .clip = 103 }, .looping = false },
    };

    const cond_walk = [_]animation.TransitionCondition{
        .{ .param_id = 1, .op = .gt, .threshold = .{ .float = 0.1 } },
    };
    const cond_jump = [_]animation.TransitionCondition{
        .{ .param_id = 2, .op = .triggered },
    };
    const cond_hurt = [_]animation.TransitionCondition{
        .{ .param_id = 3, .op = .triggered },
    };

    const transitions = [_]animation.StateTransition{
        .{ .from_state = 1, .to_state = 2, .priority = 1, .duration_s = 0.5, .conditions = &cond_walk },
        .{ .from_state = 1, .to_state = 3, .priority = 5, .duration_s = 0.2, .conditions = &cond_jump },
        .{ .from_state = 3, .to_state = 1, .priority = 1, .exit_time = 0.4, .duration_s = 0.0 },
        .{ .any_state = true, .to_state = 4, .priority = 10, .duration_s = 0.1, .can_interrupt = true, .conditions = &cond_hurt },
    };

    const sm = animation.AnimationStateMachine{
        .states = &states,
        .transitions = &transitions,
        .initial_state_id = 1,
    };
    try sm.validate();

    const defs = [_]animation.ParameterDef{
        .{ .id = 1, .name = "speed", .default_value = .{ .float = 0.0 } },
        .{ .id = 2, .name = "jump", .default_value = .{ .trigger = false } },
        .{ .id = 3, .name = "hurt", .default_value = .{ .trigger = false } },
    };
    var params = try animation.ParameterSet.initFromDefs(&defs);
    var rt = animation.StateMachineRuntime.init(&sm);

    // Both walk (priority 1) and jump (priority 5) are satisfied -> jump wins, jump trigger consumed.
    _ = params.setFloat(1, 2.0);
    _ = params.setTrigger(2);
    rt.step(&sm, &params, 0.1);
    try std.testing.expectEqual(@as(u32, 3), rt.current_state);
    try std.testing.expect(!params.isTriggered(2));
    try std.testing.expect(rt.active_transition != null);

    // Interrupt active transition with hurt (any_state, can_interrupt = true).
    _ = params.setTrigger(3);
    rt.step(&sm, &params, 0.05);
    try std.testing.expectEqual(@as(u32, 4), rt.current_state);
    try std.testing.expect(!params.isTriggered(3));
    try std.testing.expectEqual(@as(?u32, 3), rt.prev_state);
    try std.testing.expect(rt.interrupted_blend_alpha > 0.0);

    // Test exit_time on jump -> idle.
    rt = animation.StateMachineRuntime{ .current_state = 3 };
    rt.step(&sm, &params, 0.2);
    try std.testing.expectEqual(@as(u32, 3), rt.current_state);
    rt.step(&sm, &params, 0.25);
    try std.testing.expectEqual(@as(u32, 1), rt.current_state);
}

test "RootMotionExtractor loop wrap and zeroVisualRoot" {
    var ext = animation.RootMotionExtractor{};
    const start_pose = animation.BonePose{ .translation = .{ 0.0, 0.0, 0.0 } };
    const end_pose = animation.BonePose{ .translation = .{ 0.0, 0.0, 10.0 } };

    // First sample establishes baseline (zero delta).
    const d0 = ext.extract(.{ .translation = .{ 0.0, 0.0, 8.0 } }, false, start_pose, end_pose);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), d0.translation[2], 1e-5);

    // Normal forward step: 8.0 -> 9.5 = +1.5
    const d1 = ext.extract(.{ .translation = .{ 0.0, 0.0, 9.5 } }, false, start_pose, end_pose);
    try std.testing.expectApproxEqAbs(@as(f32, 1.5), d1.translation[2], 1e-5);

    // Loop wrap: 9.5 -> 10.0 (+0.5) then 0.0 -> 1.0 (+1.0) = +1.5 (no -8.5 snap!)
    const d2 = ext.extract(.{ .translation = .{ 0.0, 0.0, 1.0 } }, true, start_pose, end_pose);
    try std.testing.expectApproxEqAbs(@as(f32, 1.5), d2.translation[2], 1e-5);

    var visual_root = animation.BonePose{
        .translation = .{ 1.0, 2.0, 3.0 },
        .rotation = .{ 0.0, 0.7071, 0.0, 0.7071 },
    };
    animation.RootMotionExtractor.zeroVisualRoot(&visual_root);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), visual_root.translation[0], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), visual_root.rotation[3], 1e-6);
}

test "BoneAttachment syncs transform and safely no-ops when bone or skeleton despawned" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();

    try app.registerModule(animation.module());
    try app.addSystem(.{
        .name = "test.sync_attachments",
        .stage = .update,
        .run = animation.syncBoneAttachmentsSystem,
    });
    try app.initialize();

    const skel = try app.world.spawn();
    const bone = try app.world.spawn();
    const sword = try app.world.spawn();

    var bone_gxf = scene.incremental.GlobalTransform3D{};
    bone_gxf.m[12] = 5.0;
    bone_gxf.m[13] = 2.0;
    bone_gxf.m[14] = -1.0;
    try app.world.set(bone, scene.incremental.GlobalTransform3D, bone_gxf);

    try app.world.set(sword, scene.incremental.LocalTransform3D, .{});
    try app.world.set(sword, scene.incremental.GlobalTransform3D, .{});
    try app.world.set(sword, animation.BoneAttachment, .{
        .skeleton_entity = skel,
        .bone_entity = bone,
        .offset_pos = .{ 0.0, 1.0, 0.0 },
    });

    try app.tick(0.016);
    const sword_lxf = app.world.getConst(sword, scene.incremental.LocalTransform3D).?;
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), sword_lxf.translation[0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 3.0), sword_lxf.translation[1], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), sword_lxf.translation[2], 1e-4);

    // Despawn bone and verify system does not crash or corrupt sword transform.
    try std.testing.expect(try app.world.despawn(bone));
    try app.tick(0.016);
    const sword_after = app.world.getConst(sword, scene.incremental.LocalTransform3D).?;
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), sword_after.translation[0], 1e-4);
}

test "LookAt and TwoBoneIK handle normal, unreachable, and degenerate poses safely" {
    const q_look = animation.solveLookAt(
        .{ 0.0, 0.0, 0.0 },
        .{ 0.0, 0.0, 1.0 },
        .{ 10.0, 0.0, 0.0 },
        .{ .max_yaw_rad = 0.5, .max_pitch_rad = 0.5, .weight = 1.0 },
    );
    const q_len = @sqrt(q_look[0] * q_look[0] + q_look[1] * q_look[1] + q_look[2] * q_look[2] + q_look[3] * q_look[3]);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), q_len, 1e-5);

    // Degenerate look-at (target == origin) returns identity.
    const q_deg = animation.solveLookAt(.{ 0, 0, 0 }, .{ 0, 0, 1 }, .{ 0, 0, 0 }, .{});
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), q_deg[3], 1e-5);

    // Reachable 2-bone IK.
    const reach = animation.TwoBoneIK.solveTwoBone(
        .{ 0, 0, 0 },
        .{ 0, 1, 0 },
        .{ 0, 2, 0 },
        .{ 0, 1.2, 0.8 },
        .{ 0, 1, 1 },
    );
    try std.testing.expect(reach.reached);
    try std.testing.expect(std.math.isFinite(reach.root_rotation[3]));
    try std.testing.expect(std.math.isFinite(reach.mid_rotation[3]));

    // Unreachable 2-bone IK (target far beyond L1 + L2).
    const far = animation.TwoBoneIK.solveTwoBone(
        .{ 0, 0, 0 },
        .{ 0, 1, 0 },
        .{ 0, 2, 0 },
        .{ 0, 100, 0 },
        .{ 0, 1, 0 }, // collinear pole too
    );
    try std.testing.expect(!far.reached);
    try std.testing.expect(std.math.isFinite(far.root_rotation[3]));
    try std.testing.expect(std.math.isFinite(far.mid_rotation[3]));
}

test "AnimationControllerAsset validation catches invalid schemas and accepts valid ones" {
    const valid_states = [_]animation.AnimationState{
        .{ .id = 1, .name = "idle", .kind = .{ .blend_space_1d = 7 } },
    };
    const valid_sm = [_]animation.AnimationStateMachine{
        .{ .states = &valid_states, .initial_state_id = 1 },
    };
    const valid_bs1 = [_]animation.BlendSpace1D{
        .{ .id = 7, .name = "move" },
    };
    const valid_params = [_]animation.ParameterDef{
        .{ .id = 1, .name = "speed", .default_value = .{ .float = 0.0 } },
    };

    const good = animation.AnimationControllerAsset{
        .name = "hero_controller",
        .version = 1,
        .parameters = &valid_params,
        .state_machines = &valid_sm,
        .blend_spaces_1d = &valid_bs1,
    };
    try good.validate();

    const bad_name = animation.AnimationControllerAsset{ .name = "" };
    try std.testing.expectError(error.EmptyControllerName, bad_name.validate());

    const bad_bs_ref = animation.AnimationControllerAsset{
        .name = "missing_bs",
        .state_machines = &valid_sm,
    };
    try std.testing.expectError(error.InvalidBlendSpaceReference, bad_bs_ref.validate());
}
