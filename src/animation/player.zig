//! ECS animation playback components (`AnimationPlayer`, `AnimationTarget`, `ActiveAnimation`).

const std = @import("std");
const engine = @import("engine");
const clip = @import("clip.zig");

/// Playback behavior at clip boundaries.
pub const PlaybackMode = enum {
    once,
    looping,
};

/// Clock source driving an `AnimationPlayer`.
pub const AnimationClock = enum {
    /// Advances during `.update` using `ctx.dt` (smooth visuals).
    frame,
    /// Advances during `.fixed_update` before `physics.sync_in` (deterministic gameplay/kinematics).
    fixed,
};

/// Single active clip instance playing on an `AnimationPlayer`.
pub const ActiveAnimation = struct {
    clip_id: u64 = 0,
    weight: f32 = 1.0,
    speed: f32 = 1.0,
    seek_time: f32 = 0.0,
    last_seek_time: ?f32 = null,
    mode: PlaybackMode = .looping,
    paused: bool = false,
    completed: bool = false,
};

/// ECS component placed on the root entity of an animated hierarchy (e.g. glTF scene root).
pub const AnimationPlayer = struct {
    pub const MAX_ACTIVE: usize = 8;

    clock: AnimationClock = .frame,
    active: [MAX_ACTIVE]ActiveAnimation = @splat(.{}),
    active_count: usize = 0,

    /// Starts or replaces playback of `clip_id` with weight `1.0`.
    pub fn play(self: *AnimationPlayer, clip_id: u64, mode: PlaybackMode) void {
        for (self.active[0..self.active_count]) |*a| {
            if (a.clip_id == clip_id) {
                a.weight = 1.0;
                a.seek_time = 0.0;
                a.last_seek_time = null;
                a.mode = mode;
                a.paused = false;
                a.completed = false;
                return;
            }
        }
        if (self.active_count < MAX_ACTIVE) {
            self.active[self.active_count] = .{
                .clip_id = clip_id,
                .mode = mode,
            };
            self.active_count += 1;
        } else {
            self.active[0] = .{
                .clip_id = clip_id,
                .mode = mode,
            };
        }
    }

    /// Stops and removes `clip_id` from active playback.
    pub fn stop(self: *AnimationPlayer, clip_id: u64) void {
        var i: usize = 0;
        while (i < self.active_count) {
            if (self.active[i].clip_id == clip_id) {
                self.active[i] = self.active[self.active_count - 1];
                self.active_count -= 1;
            } else {
                i += 1;
            }
        }
    }

    pub fn stopAll(self: *AnimationPlayer) void {
        self.active_count = 0;
    }

    pub fn get(self: *AnimationPlayer, clip_id: u64) ?*ActiveAnimation {
        for (self.active[0..self.active_count]) |*a| {
            if (a.clip_id == clip_id) return a;
        }
        return null;
    }
};

/// ECS component placed on each animatable node/bone entity, linking it to its `AnimationPlayer`.
pub const AnimationTarget = struct {
    id: clip.TargetId,
    player: engine.EntityHandle,
};
