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
    var buf = try animation.PoseBuffer.init(std.testing.allocator, 4);
    defer buf.deinit();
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
    animation.RootMotionExtractor.zeroVisualRoot(&visual_root, animation.BonePose.identity);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), visual_root.translation[0], 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), visual_root.rotation[3], 1e-6);
}

test "BoneAttachment syncs transform and safely no-ops when bone or skeleton despawned" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();

    try app.registerModule(animation.module());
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
    const valid_bs1_samples = [_]animation.Sample1D{
        .{ .position = 0.0, .clip_id = 10 },
    };
    const valid_bs1 = [_]animation.BlendSpace1D{
        .{ .id = 7, .name = "move", .param_x_id = 1, .samples = &valid_bs1_samples },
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

fn makeTranslationClip(
    allocator: std.mem.Allocator,
    target: animation.TargetId,
    duration: f32,
    p0: [3]f32,
    p1: [3]f32,
) !animation.AnimationClip {
    var c = try animation.AnimationClip.init(allocator, duration, "test_clip");
    errdefer c.deinit();
    try c.addVec3Track(target, .translation, &.{ 0.0, duration }, &.{ p0, p1 }, .linear);
    return c;
}

test "Dynamic PoseBuffer supports 200+ bones without truncation" {
    var buf = try animation.PoseBuffer.init(std.testing.allocator, 200);
    defer buf.deinit();
    try std.testing.expectEqual(@as(usize, 200), buf.bone_count);

    buf.setTargetId(199, 9999);
    buf.setRestPose(199, .{ .translation = .{ 1.0, 2.0, 3.0 } });
    try std.testing.expectEqual(@as(?usize, 199), buf.findBoneByTargetId(9999));
    try std.testing.expectApproxEqAbs(@as(f32, 3.0), buf.getPose(199).translation[2], 1e-5);

    buf.setPose(199, .{ .translation = .{ 4.0, 5.0, 6.0 } });
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), buf.getPose(199).translation[0], 1e-5);

    try buf.resize(250);
    try std.testing.expectEqual(@as(usize, 250), buf.bone_count);
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), buf.getPose(199).translation[0], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), buf.getPose(249).translation[0], 1e-5);

    var copy = try animation.PoseBuffer.init(std.testing.allocator, 1);
    defer copy.deinit();
    try copy.copyFrom(&buf);
    try std.testing.expectEqual(@as(usize, 250), copy.bone_count);
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), copy.getPose(199).translation[0], 1e-5);
}

test "AnimationControllerAsset register/retain/release lifecycle and expanded validation errors" {
    var svc = animation.AnimationService.init(std.testing.allocator);
    defer svc.deinit();

    const params = [_]animation.ParameterDef{
        .{ .id = 1, .name = "speed", .default_value = .{ .float = 0.0 } },
        .{ .id = 2, .name = "is_airborne", .default_value = .{ .bool_ = false } },
    };
    const bs_samples = [_]animation.Sample1D{
        .{ .position = 0.0, .clip_id = 1 },
        .{ .position = 5.0, .clip_id = 2 },
    };
    const bs1 = [_]animation.BlendSpace1D{
        .{ .id = 10, .name = "locomotion", .param_x_id = 1, .samples = &bs_samples },
    };
    const conds_ok = [_]animation.TransitionCondition{
        .{ .param_id = 2, .op = .is_true },
    };
    const states_ok = [_]animation.AnimationState{
        .{ .id = 1, .name = "idle", .kind = .{ .blend_space_1d = 10 } },
        .{ .id = 2, .name = "air", .kind = .{ .clip = 3 } },
    };
    const trans_ok = [_]animation.StateTransition{
        .{ .from_state = 1, .to_state = 2, .duration_s = 0.2, .conditions = &conds_ok },
    };
    const sms_ok = [_]animation.AnimationStateMachine{
        .{ .states = &states_ok, .transitions = &trans_ok, .initial_state_id = 1 },
    };

    const ctrl = animation.AnimationControllerAsset{
        .name = "lifecycle_ctrl",
        .parameters = &params,
        .state_machines = &sms_ok,
        .blend_spaces_1d = &bs1,
    };
    try ctrl.validate();
    try ctrl.validateWithClips(&.{ 1, 2, 3 });
    try std.testing.expectError(error.InvalidClipReference, ctrl.validateWithClips(&.{ 1, 2 }));

    const ctrl_id = try svc.registerController(ctrl);
    try std.testing.expect(svc.getController(ctrl_id) != null);
    try std.testing.expect(svc.retainController(ctrl_id));
    try std.testing.expect(!svc.releaseController(ctrl_id)); // ref_count 2 -> 1
    try std.testing.expect(svc.getController(ctrl_id) != null);
    try std.testing.expect(svc.releaseController(ctrl_id)); // ref_count 1 -> 0 (destroyed)
    try std.testing.expect(svc.getController(ctrl_id) == null);

    // Type mismatch: bool param with .gt float threshold.
    const bad_conds = [_]animation.TransitionCondition{
        .{ .param_id = 2, .op = .gt, .threshold = .{ .float = 1.0 } },
    };
    const bad_trans = [_]animation.StateTransition{
        .{ .from_state = 1, .to_state = 2, .conditions = &bad_conds },
    };
    const bad_sm_type = [_]animation.AnimationStateMachine{
        .{ .states = &states_ok, .transitions = &bad_trans, .initial_state_id = 1 },
    };
    const bad_type_ctrl = animation.AnimationControllerAsset{
        .name = "bad_type",
        .parameters = &params,
        .state_machines = &bad_sm_type,
        .blend_spaces_1d = &bs1,
    };
    try std.testing.expectError(error.IncompatibleParameterType, bad_type_ctrl.validate());

    // Empty blend space error.
    const empty_bs = [_]animation.BlendSpace1D{.{ .id = 10, .name = "empty" }};
    const empty_bs_ctrl = animation.AnimationControllerAsset{
        .name = "empty_bs",
        .parameters = &params,
        .state_machines = &sms_ok,
        .blend_spaces_1d = &empty_bs,
    };
    try std.testing.expectError(error.EmptyBlendSpace, empty_bs_ctrl.validate());

    // Unsorted 1D samples error.
    const unsorted_samples = [_]animation.Sample1D{
        .{ .position = 2.0, .clip_id = 1 },
        .{ .position = 1.0, .clip_id = 2 },
    };
    const unsorted_bs = [_]animation.BlendSpace1D{.{ .id = 10, .name = "unsorted", .samples = &unsorted_samples }};
    const unsorted_ctrl = animation.AnimationControllerAsset{
        .name = "unsorted",
        .parameters = &params,
        .state_machines = &sms_ok,
        .blend_spaces_1d = &unsorted_bs,
    };
    try std.testing.expectError(error.UnsortedBlendSpaceSamples, unsorted_ctrl.validate());

    // Self-transition error.
    const self_trans = [_]animation.StateTransition{
        .{ .from_state = 1, .to_state = 1 },
    };
    const self_sm = [_]animation.AnimationStateMachine{
        .{ .states = &states_ok, .transitions = &self_trans, .initial_state_id = 1 },
    };
    const self_ctrl = animation.AnimationControllerAsset{
        .name = "self_tr",
        .parameters = &params,
        .state_machines = &self_sm,
        .blend_spaces_1d = &bs1,
    };
    try std.testing.expectError(error.SelfTransition, self_ctrl.validate());

    // Negative duration error.
    const neg_trans = [_]animation.StateTransition{
        .{ .from_state = 1, .to_state = 2, .duration_s = -0.5 },
    };
    const neg_sm = [_]animation.AnimationStateMachine{
        .{ .states = &states_ok, .transitions = &neg_trans, .initial_state_id = 1 },
    };
    const neg_ctrl = animation.AnimationControllerAsset{
        .name = "neg_dur",
        .parameters = &params,
        .state_machines = &neg_sm,
        .blend_spaces_1d = &bs1,
    };
    try std.testing.expectError(error.NegativeDuration, neg_ctrl.validate());
}

test "Animator ECS runtime drives AnimationTarget LocalTransform3D (Idle -> Walk -> Run)" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();
    try app.registerModule(animation.module());
    try app.initialize();

    const svc = app.resources.get(animation.AnimationService).?;
    const bone_tid = animation.targetIdFromName("Spine");

    const idle_id = try svc.registerClip(try makeTranslationClip(std.testing.allocator, bone_tid, 1.0, .{ 0, 0, 0 }, .{ 0, 0, 0 }));
    const walk_id = try svc.registerClip(try makeTranslationClip(std.testing.allocator, bone_tid, 1.0, .{ 2, 0, 0 }, .{ 2, 0, 0 }));
    const run_id = try svc.registerClip(try makeTranslationClip(std.testing.allocator, bone_tid, 1.0, .{ 6, 0, 0 }, .{ 6, 0, 0 }));

    const params = [_]animation.ParameterDef{
        .{ .id = 1, .name = "speed", .default_value = .{ .float = 0.0 } },
    };
    const bs_samples = [_]animation.Sample1D{
        .{ .position = 1.0, .clip_id = walk_id },
        .{ .position = 5.0, .clip_id = run_id },
    };
    const bs1 = [_]animation.BlendSpace1D{
        .{ .id = 1, .name = "move", .param_x_id = 1, .samples = &bs_samples },
    };
    const cond_move = [_]animation.TransitionCondition{
        .{ .param_id = 1, .op = .gt, .threshold = .{ .float = 0.5 } },
    };
    const states = [_]animation.AnimationState{
        .{ .id = 1, .name = "idle", .kind = .{ .clip = idle_id } },
        .{ .id = 2, .name = "move", .kind = .{ .blend_space_1d = 1 } },
    };
    const transitions = [_]animation.StateTransition{
        .{ .from_state = 1, .to_state = 2, .duration_s = 0.0, .conditions = &cond_move },
    };
    const sms = [_]animation.AnimationStateMachine{
        .{ .states = &states, .transitions = &transitions, .initial_state_id = 1 },
    };
    const ctrl_id = try svc.registerController(.{
        .name = "loco",
        .parameters = &params,
        .state_machines = &sms,
        .blend_spaces_1d = &bs1,
    });

    const rig = try app.world.spawn();
    const bone = try app.world.spawn();
    try app.world.set(rig, animation.Animator, .{ .controller_id = ctrl_id });
    try app.world.set(bone, scene.incremental.LocalTransform3D, .{});
    try app.world.set(bone, animation.AnimationTarget, .{ .id = bone_tid, .player = rig });

    // Frame 1: Idle -> translation.x == 0.
    try app.tick(0.016);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), app.world.getConst(bone, scene.incremental.LocalTransform3D).?.translation[0], 1e-4);

    // Transition to Walk (speed = 1.0 -> walk_id, x == 2.0).
    _ = app.world.get(rig, animation.Animator).?.params.setFloat(1, 1.0);
    try app.tick(0.016);
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), app.world.getConst(bone, scene.incremental.LocalTransform3D).?.translation[0], 1e-4);

    // Blend Space -> Run (speed = 5.0 -> run_id, x == 6.0).
    _ = app.world.get(rig, animation.Animator).?.params.setFloat(1, 5.0);
    try app.tick(0.016);
    try std.testing.expectApproxEqAbs(@as(f32, 6.0), app.world.getConst(bone, scene.incremental.LocalTransform3D).?.translation[0], 1e-4);
}

test "Transition interruption preserves composite pose without snapping" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();
    try app.registerModule(animation.module());
    try app.initialize();

    const svc = app.resources.get(animation.AnimationService).?;
    const bone_tid = animation.targetIdFromName("Arm");

    // State 1 = x=0, State 2 = x=10, State 3 = x=10.
    const c1 = try svc.registerClip(try makeTranslationClip(std.testing.allocator, bone_tid, 1.0, .{ 0, 0, 0 }, .{ 0, 0, 0 }));
    const c2 = try svc.registerClip(try makeTranslationClip(std.testing.allocator, bone_tid, 1.0, .{ 10, 0, 0 }, .{ 10, 0, 0 }));
    const c3 = try svc.registerClip(try makeTranslationClip(std.testing.allocator, bone_tid, 1.0, .{ 10, 0, 0 }, .{ 10, 0, 0 }));

    const params = [_]animation.ParameterDef{
        .{ .id = 1, .name = "go2", .default_value = .{ .bool_ = false } },
        .{ .id = 2, .name = "hurt", .default_value = .{ .trigger = false } },
    };
    const cond2 = [_]animation.TransitionCondition{.{ .param_id = 1, .op = .is_true }};
    const cond3 = [_]animation.TransitionCondition{.{ .param_id = 2, .op = .triggered }};
    const states = [_]animation.AnimationState{
        .{ .id = 1, .name = "s1", .kind = .{ .clip = c1 } },
        .{ .id = 2, .name = "s2", .kind = .{ .clip = c2 } },
        .{ .id = 3, .name = "s3", .kind = .{ .clip = c3 } },
    };
    const transitions = [_]animation.StateTransition{
        .{ .from_state = 1, .to_state = 2, .priority = 1, .duration_s = 1.0, .conditions = &cond2 },
        .{ .any_state = true, .to_state = 3, .priority = 10, .duration_s = 1.0, .can_interrupt = true, .conditions = &cond3 },
    };
    const sms = [_]animation.AnimationStateMachine{
        .{ .states = &states, .transitions = &transitions, .initial_state_id = 1 },
    };
    const ctrl_id = try svc.registerController(.{ .name = "int_ctrl", .parameters = &params, .state_machines = &sms });

    const rig = try app.world.spawn();
    const bone = try app.world.spawn();
    try app.world.set(rig, animation.Animator, .{ .controller_id = ctrl_id });
    try app.world.set(bone, scene.incremental.LocalTransform3D, .{});
    try app.world.set(bone, animation.AnimationTarget, .{ .id = bone_tid, .player = rig });

    // Initialize runtime, then start transition 1 -> 2 and advance 0.5s -> midpoint pose x = 5.0.
    try app.tick(0.016);
    _ = app.world.get(rig, animation.Animator).?.params.setBool(1, true);
    try app.tick(0.0); // starts transition 1 -> 2
    try app.tick(0.5); // advances transition halfway (alpha = 0.5 -> x = 5.0)
    const mid_x = app.world.getConst(bone, scene.incremental.LocalTransform3D).?.translation[0];
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), mid_x, 1e-4);

    // Interrupt with hurt -> 3 (duration 1.0s). At dt=0.0, composite pose must stay near 5.0, not snap to 10.0!
    _ = app.world.get(rig, animation.Animator).?.params.setTrigger(2);
    try app.tick(0.0);
    const post_int_x = app.world.getConst(bone, scene.incremental.LocalTransform3D).?.translation[0];
    try std.testing.expectApproxEqAbs(@as(f32, 5.0), post_int_x, 1e-4);
    try std.testing.expect(app.world.getConst(rig, animation.Animator).?.layers[0].state_machine.interrupted_pose != null);
}

test "Multi-layer blending (override + additive with AnimationMask)" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();
    try app.registerModule(animation.module());
    try app.initialize();

    const svc = app.resources.get(animation.AnimationService).?;
    const leg_tid = animation.targetIdFromName("Leg");
    const arm_tid = animation.targetIdFromName("Arm");

    var base_clip = try animation.AnimationClip.init(std.testing.allocator, 1.0, "base");
    try base_clip.addVec3Track(leg_tid, .translation, &.{ 0.0, 1.0 }, &.{ .{ 1, 0, 0 }, .{ 1, 0, 0 } }, .linear);
    try base_clip.addVec3Track(arm_tid, .translation, &.{ 0.0, 1.0 }, &.{ .{ 2, 0, 0 }, .{ 2, 0, 0 } }, .linear);
    const base_id = try svc.registerClip(base_clip);

    var add_clip = try animation.AnimationClip.init(std.testing.allocator, 1.0, "add");
    try add_clip.addVec3Track(leg_tid, .translation, &.{ 0.0, 1.0 }, &.{ .{ 10, 0, 0 }, .{ 10, 0, 0 } }, .linear);
    try add_clip.addVec3Track(arm_tid, .translation, &.{ 0.0, 1.0 }, &.{ .{ 0.5, 0, 0 }, .{ 0.5, 0, 0 } }, .linear);
    const add_id = try svc.registerClip(add_clip);

    const s0 = [_]animation.AnimationState{.{ .id = 1, .name = "base", .kind = .{ .clip = base_id } }};
    const s1 = [_]animation.AnimationState{.{ .id = 1, .name = "add", .kind = .{ .clip = add_id } }};
    const sms = [_]animation.AnimationStateMachine{
        .{ .states = &s0, .initial_state_id = 1 },
        .{ .states = &s1, .initial_state_id = 1 },
    };
    const ctrl_id = try svc.registerController(.{ .name = "layers_ctrl", .state_machines = &sms });

    var arm_mask = animation.AnimationMask{};
    arm_mask.add(arm_tid);

    var anim_comp = animation.Animator{ .controller_id = ctrl_id, .layer_count = 2 };
    anim_comp.layers[0] = .{ .id = 0, .weight = 1.0, .blend_mode = .override, .state_machine = .{ .current_state = 1 } };
    anim_comp.layers[1] = .{ .id = 1, .weight = 1.0, .blend_mode = .additive, .mask = arm_mask, .state_machine = .{ .current_state = 1 } };

    const rig = try app.world.spawn();
    const leg = try app.world.spawn();
    const arm = try app.world.spawn();
    try app.world.set(rig, animation.Animator, anim_comp);
    try app.world.set(leg, scene.incremental.LocalTransform3D, .{});
    try app.world.set(leg, animation.AnimationTarget, .{ .id = leg_tid, .player = rig });
    try app.world.set(arm, scene.incremental.LocalTransform3D, .{});
    try app.world.set(arm, animation.AnimationTarget, .{ .id = arm_tid, .player = rig });

    try app.tick(0.016);
    // Leg is masked out from layer 1 -> stays at base 1.0.
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), app.world.getConst(leg, scene.incremental.LocalTransform3D).?.translation[0], 1e-4);
    // Arm receives additive +0.5 on top of base 2.0 -> 2.5.
    try std.testing.expectApproxEqAbs(@as(f32, 2.5), app.world.getConst(arm, scene.incremental.LocalTransform3D).?.translation[0], 1e-4);
}

test "BoneAttachment converts to parent-local space when Parent is present" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();
    try app.registerModule(animation.module());
    try app.initialize();

    const skel = try app.world.spawn();
    const bone = try app.world.spawn();
    const holder = try app.world.spawn();
    const sword = try app.world.spawn();

    var bone_gxf = scene.incremental.GlobalTransform3D{};
    bone_gxf.m[12] = 10.0;
    try app.world.set(bone, scene.incremental.GlobalTransform3D, bone_gxf);

    var holder_gxf = scene.incremental.GlobalTransform3D{};
    holder_gxf.m[12] = 4.0;
    try app.world.set(holder, scene.incremental.GlobalTransform3D, holder_gxf);

    try app.world.set(sword, scene.Parent, .{ .entity = holder });
    try app.world.set(sword, scene.incremental.LocalTransform3D, .{});
    try app.world.set(sword, scene.incremental.GlobalTransform3D, .{});
    try app.world.set(sword, animation.BoneAttachment, .{
        .skeleton_entity = skel,
        .bone_entity = bone,
        .offset_pos = .{ 1.0, 0.0, 0.0 },
    });

    try app.tick(0.016);
    // World target = 10 + 1 = 11; parent is at 4 -> local translation must be 7.
    const sword_lxf = app.world.getConst(sword, scene.incremental.LocalTransform3D).?;
    try std.testing.expectApproxEqAbs(@as(f32, 7.0), sword_lxf.translation[0], 1e-4);
}

test "RootMotion integrated with Animator preserves non-identity rest pose" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();
    try app.registerModule(animation.module());
    try app.initialize();

    const svc = app.resources.get(animation.AnimationService).?;
    const root_tid = animation.targetIdFromName("Root");

    // Clip moves root along +Z from 1.0 to 3.0 over 1.0s.
    const walk_id = try svc.registerClip(try makeTranslationClip(std.testing.allocator, root_tid, 1.0, .{ 0, 1, 1 }, .{ 0, 1, 3 }));
    const states = [_]animation.AnimationState{.{ .id = 1, .name = "walk", .kind = .{ .clip = walk_id } }};
    const sms = [_]animation.AnimationStateMachine{.{ .states = &states, .initial_state_id = 1 }};
    const ctrl_id = try svc.registerController(.{ .name = "rm_ctrl", .state_machines = &sms });

    const rig = try app.world.spawn();
    const root_bone = try app.world.spawn();
    try app.world.set(rig, animation.Animator, .{ .controller_id = ctrl_id, .root_bone_target = root_tid });
    // Non-identity rest pose Y = 1.0, Z = 1.0.
    try app.world.set(root_bone, scene.incremental.LocalTransform3D, .{ .translation = .{ 0.0, 1.0, 1.0 } });
    try app.world.set(root_bone, animation.AnimationTarget, .{ .id = root_tid, .player = rig });

    try app.tick(0.25); // baseline sample at t=0.25 (z=1.5)
    try app.tick(0.25); // t=0.50 (z=2.0) -> delta Z = +0.5
    const rm = app.world.getConst(rig, animation.Animator).?.root_motion;
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), rm.translation[2], 1e-4);

    // Visual root must be reset to its non-identity rest pose (Y=1.0, Z=1.0), not zeroed to (0,0,0)!
    const root_lxf = app.world.getConst(root_bone, scene.incremental.LocalTransform3D).?;
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), root_lxf.translation[1], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), root_lxf.translation[2], 1e-4);
}

test "IK components apply in default animation.module() pipeline" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();
    try app.registerModule(animation.module());
    try app.initialize();

    const head = try app.world.spawn();
    try app.world.set(head, scene.incremental.LocalTransform3D, .{});
    try app.world.set(head, animation.IKRig, .{ .enabled = true, .weight = 1.0 });
    try app.world.set(head, animation.LookAtConstraintComponent, .{
        .target_position = .{ 5.0, 0.0, 5.0 },
        .forward = .{ 0.0, 0.0, 1.0 },
    });

    try app.tick(0.016);
    const lxf = app.world.getConst(head, scene.incremental.LocalTransform3D).?;
    // Looking toward (+5, 0, +5) from origin rotates away from identity quaternion (w < 1.0).
    try std.testing.expect(lxf.rotation[3] < 0.99);
}
