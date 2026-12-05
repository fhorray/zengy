const std = @import("std");
const engine = @import("engine");
const scene = @import("scene");
const animation = @import("animation");
const LocalTransform3D = scene.incremental.LocalTransform3D;

test "TargetId path hashing is deterministic and distinguishes hierarchy paths" {
    const a = animation.targetIdFromPath(&.{ "Root", "Arm", "Hand" });
    const b = animation.targetIdFromPath(&.{ "Root", "Arm", "Hand" });
    const c = animation.targetIdFromPath(&.{ "Root", "Leg", "Hand" });
    try std.testing.expectEqual(a, b);
    try std.testing.expect(a != c);
}

test "AnimationClip samples step, linear, and cubic_spline curves" {
    var clip = try animation.AnimationClip.init(std.testing.allocator, 2.0, "test_clip");
    defer clip.deinit();

    const t_step = animation.targetIdFromName("StepNode");
    try clip.addVec3Track(t_step, .translation, &.{ 0.0, 1.0 }, &.{
        .{ 0, 0, 0 },
        .{ 10, 0, 0 },
    }, .step);

    const t_lin = animation.targetIdFromName("LinNode");
    try clip.addVec3Track(t_lin, .translation, &.{ 0.0, 2.0 }, &.{
        .{ 0, 0, 0 },
        .{ 4, 8, 12 },
    }, .linear);

    const t_cub = animation.targetIdFromName("CubNode");
    // [in_tangent, value, out_tangent] per keyframe
    try clip.addVec3Track(t_cub, .translation, &.{ 0.0, 1.0 }, &.{
        .{ 0, 0, 0 }, .{ 0, 0, 0 }, .{ 0, 0, 0 },
        .{ 0, 0, 0 }, .{ 2, 0, 0 }, .{ 0, 0, 0 },
    }, .cubic_spline);

    try std.testing.expectApproxEqAbs(@as(f32, 0.0), clip.sampleTarget(t_step, 0.5).translation[0], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 10.0), clip.sampleTarget(t_step, 1.0).translation[0], 1e-5);

    const lin_mid = clip.sampleTarget(t_lin, 1.0).translation;
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), lin_mid[0], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 4.0), lin_mid[1], 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 6.0), lin_mid[2], 1e-5);

    // At t = 0.5 with zero tangents, Hermite h01(0.5) = 0.5 -> value = 1.0
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), clip.sampleTarget(t_cub, 0.5).translation[0], 1e-5);
}

test "AnimationPlayer ECS integration: frame clock, multi-clip blend, and EventBus events" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();
    try app.registerModule(animation.module());
    try app.initialize();

    const svc = app.resources.get(animation.AnimationService).?;
    const target_id = animation.targetIdFromName("BoneA");

    var clip_a = try animation.AnimationClip.init(std.testing.allocator, 1.0, "a");
    try clip_a.addVec3Track(target_id, .translation, &.{ 0.0, 1.0 }, &.{ .{ 0, 0, 0 }, .{ 10, 0, 0 } }, .linear);
    try clip_a.addEvent(.{ .time_s = 0.25, .name = "step_sound" });
    const id_a = try svc.registerClip(clip_a);

    var clip_b = try animation.AnimationClip.init(std.testing.allocator, 1.0, "b");
    try clip_b.addVec3Track(target_id, .translation, &.{ 0.0, 1.0 }, &.{ .{ 0, 0, 0 }, .{ 0, 10, 0 } }, .linear);
    const id_b = try svc.registerClip(clip_b);

    const player_ent = try app.world.spawn();
    var p = animation.AnimationPlayer{};
    p.play(id_a, .looping);
    p.play(id_b, .looping);
    try app.world.set(player_ent, animation.AnimationPlayer, p);

    const bone_ent = try app.world.spawn();
    try app.world.set(bone_ent, LocalTransform3D, .{});
    try app.world.set(bone_ent, animation.AnimationTarget, .{ .id = target_id, .player = player_ent });

    const EventCounter = struct {
        var count: usize = 0;
        fn onEvent(_: ?*anyopaque, _: engine.events.EventEnvelope) void {
            count += 1;
        }
    };
    EventCounter.count = 0;
    _ = try app.events.subscribe(9999, "animation.event", EventCounter.onEvent, null);

    try app.tick(0.5);
    const xf = app.world.getConst(bone_ent, LocalTransform3D).?;
    // Equal weights (1.0 each) at t = 0.5: clip_a = (5,0,0), clip_b = (0,5,0) -> avg (2.5, 2.5, 0)
    try std.testing.expectApproxEqAbs(@as(f32, 2.5), xf.translation[0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 2.5), xf.translation[1], 1e-4);
    try std.testing.expectEqual(@as(usize, 1), EventCounter.count);
}

test "SkinnedMesh and JointMatrices compute palette from animated joint hierarchy" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();
    try app.registerModule(scene.module());
    try app.registerModule(animation.module());
    try app.initialize();

    const svc = app.resources.get(animation.AnimationService).?;
    const joint_tid = animation.targetIdFromName("Joint0");
    var clip = try animation.AnimationClip.init(std.testing.allocator, 1.0, "move_joint");
    try clip.addVec3Track(joint_tid, .translation, &.{ 0.0, 1.0 }, &.{
        .{ 0, 0, 0 },
        .{ 0, 4, 0 },
    }, .linear);
    const cid = try svc.registerClip(clip);

    const root = try app.world.spawn();
    try app.world.set(root, LocalTransform3D, .{});
    try app.world.set(root, scene.incremental.GlobalTransform3D, .{});
    var p = animation.AnimationPlayer{};
    p.play(cid, .looping);
    try app.world.set(root, animation.AnimationPlayer, p);

    const joint = try app.world.spawn();
    try app.world.set(joint, LocalTransform3D, .{});
    try app.world.set(joint, scene.incremental.GlobalTransform3D, .{});
    try app.world.set(joint, scene.Parent, .{ .entity = root });
    try app.world.set(joint, animation.AnimationTarget, .{ .id = joint_tid, .player = root });

    const mesh_ent = try app.world.spawn();
    try app.world.set(mesh_ent, LocalTransform3D, .{});
    try app.world.set(mesh_ent, scene.incremental.GlobalTransform3D, .{});
    try app.world.set(mesh_ent, scene.Parent, .{ .entity = root });
    var sm = try scene.skin.SkinnedMesh.init(std.testing.allocator, &.{joint}, &.{scene.incremental.identity4});
    defer sm.deinit();
    var jm = try scene.skin.JointMatrices.init(std.testing.allocator, 1);
    defer jm.deinit();
    try app.world.set(mesh_ent, scene.skin.SkinnedMesh, sm);
    try app.world.set(mesh_ent, scene.skin.JointMatrices, jm);

    try app.tick(0.5);
    const out_jm = app.world.getConst(mesh_ent, scene.skin.JointMatrices).?;
    // At t = 0.5, joint translation.y = 2.0 -> palette[0] translation.y = 2.0 (m[13]).
    try std.testing.expectApproxEqAbs(@as(f32, 2.0), out_jm.matrices[0][13], 1e-4);
}
