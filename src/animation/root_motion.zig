//! Root motion delta extraction and visual root displacement zeroing.

const pose = @import("pose.zig");
const BonePose = pose.BonePose;

/// Per-step root motion displacement extracted from an animated root bone.
pub const RootMotionDelta = struct {
    translation: [3]f32 = .{ 0.0, 0.0, 0.0 },
    rotation: [4]f32 = .{ 0.0, 0.0, 0.0, 1.0 },

    /// Zero translation and identity rotation delta.
    pub const zero: RootMotionDelta = .{};
};

/// Extracts frame-to-frame root motion deltas from a root bone pose, handling clip loop wraps
/// cleanly and zeroing visual root displacement so motion is never double-applied.
pub const RootMotionExtractor = struct {
    has_prev: bool = false,
    prev_pose: BonePose = BonePose.identity,

    /// Resets extractor tracking state (for example on state transition or teleport).
    pub fn reset(self: *RootMotionExtractor) void {
        self.has_prev = false;
        self.prev_pose = BonePose.identity;
    }

    /// Extracts the root motion delta from `prev_pose` to `current_pose`.
    /// When `wrapped` is `true`, computes `(clip_end - prev) + (current - clip_start)` so looping
    /// clips do not produce a backward snap.
    pub fn extract(
        self: *RootMotionExtractor,
        current_pose: BonePose,
        wrapped: bool,
        clip_start: BonePose,
        clip_end: BonePose,
    ) RootMotionDelta {
        if (!self.has_prev) {
            self.prev_pose = current_pose;
            self.has_prev = true;
            return RootMotionDelta.zero;
        }

        const delta: RootMotionDelta = if (!wrapped) blk: {
            const dt = [3]f32{
                current_pose.translation[0] - self.prev_pose.translation[0],
                current_pose.translation[1] - self.prev_pose.translation[1],
                current_pose.translation[2] - self.prev_pose.translation[2],
            };
            const dr = pose.normalizeQuat(pose.quatMul(
                pose.normalizeQuat(current_pose.rotation),
                pose.quatInverse(self.prev_pose.rotation),
            ));
            break :blk .{ .translation = dt, .rotation = dr };
        } else blk: {
            const dt = [3]f32{
                (clip_end.translation[0] - self.prev_pose.translation[0]) + (current_pose.translation[0] - clip_start.translation[0]),
                (clip_end.translation[1] - self.prev_pose.translation[1]) + (current_pose.translation[1] - clip_start.translation[1]),
                (clip_end.translation[2] - self.prev_pose.translation[2]) + (current_pose.translation[2] - clip_start.translation[2]),
            };
            const dr_end = pose.normalizeQuat(pose.quatMul(
                pose.normalizeQuat(clip_end.rotation),
                pose.quatInverse(self.prev_pose.rotation),
            ));
            const dr_start = pose.normalizeQuat(pose.quatMul(
                pose.normalizeQuat(current_pose.rotation),
                pose.quatInverse(clip_start.rotation),
            ));
            const dr = pose.normalizeQuat(pose.quatMul(dr_start, dr_end));
            break :blk .{ .translation = dt, .rotation = dr };
        };

        self.prev_pose = current_pose;
        return delta;
    }

    /// Zeroes the visual translation and rotation of `root_pose` so extracted root motion
    /// is never double-applied to the rendered mesh.
    pub fn zeroVisualRoot(root_pose: *BonePose) void {
        root_pose.translation = .{ 0.0, 0.0, 0.0 };
        root_pose.rotation = .{ 0.0, 0.0, 0.0, 1.0 };
    }
};
