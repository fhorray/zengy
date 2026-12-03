const std = @import("std");
const animation = @import("engine").animation;

test "clip samples translation channels and clamps time" {
    var clip = try animation.AnimationClip.init(std.testing.allocator, 2);
    defer clip.deinit();
    const keys = [_]animation.Keyframe{
        .{ .time_s = 0, .value = .{ .translation = .{ 0, 0, 0 } } },
        .{ .time_s = 2, .value = .{ .translation = .{ 4, 2, -2 } } },
    };
    try clip.addTrack(0, .translation, &keys);
    var pose = [_]animation.Transform{.{}};
    try clip.sample(1, &pose);
    try std.testing.expectEqual([3]f32{ 2, 1, -1 }, pose[0].translation);
    try clip.sample(3, &pose);
    try std.testing.expectEqual([3]f32{ 4, 2, -2 }, pose[0].translation);
}

test "player emits crossed events in deterministic order and loops" {
    var clip = try animation.AnimationClip.init(std.testing.allocator, 1);
    defer clip.deinit();
    try clip.addEvent(.{ .time_s = 0, .name = "start" });
    try clip.addEvent(.{ .time_s = 0.5, .name = "middle" });
    var events: std.ArrayList(animation.EmittedEvent) = .empty;
    defer events.deinit(std.testing.allocator);
    var player = animation.AnimationPlayer{ .mode = .looping };
    try player.advance(&clip, 1.25, std.testing.allocator, &events);
    try std.testing.expectEqual(@as(f32, 0.25), player.time_s);
    try std.testing.expectEqual(@as(usize, 2), events.items.len);
    try std.testing.expectEqualStrings("middle", events.items[0].name);
    try std.testing.expectEqualStrings("start", events.items[1].name);
    try std.testing.expectEqual(animation.PlaybackDirection.forward, events.items[1].direction);
}

test "skeleton composes parent transforms in order" {
    const bones = [_]animation.Bone{
        .{ .bind_local = .{ .translation = .{ 3, 0, 0 } } },
        .{ .parent = 0, .bind_local = .{ .translation = .{ 0, 2, 0 } } },
    };
    var skeleton = try animation.Skeleton.init(std.testing.allocator, &bones);
    defer skeleton.deinit();
    var local: [2]animation.Transform = undefined;
    var global: [2]animation.Transform = undefined;
    try skeleton.bindPose(&local);
    try skeleton.computeGlobalPose(&local, &global);
    try std.testing.expectEqual([3]f32{ 3, 2, 0 }, global[1].translation);
}

test "pose blend interpolates translations and normalizes rotations" {
    const from = [_]animation.Transform{.{}};
    const to = [_]animation.Transform{.{ .translation = .{ 10, 0, 0 }, .rotation = .{ 0, 0, 1, 0 } }};
    var result: [1]animation.Transform = undefined;
    try animation.blendPose(&from, &to, 0.5, &result);
    try std.testing.expectEqual(@as(f32, 5), result[0].translation[0]);
    try std.testing.expectApproxEqAbs(@as(f32, 1), @sqrt(result[0].rotation[0] * result[0].rotation[0] + result[0].rotation[1] * result[0].rotation[1] + result[0].rotation[2] * result[0].rotation[2] + result[0].rotation[3] * result[0].rotation[3]), 0.0001);
}
