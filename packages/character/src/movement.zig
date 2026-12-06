//! Pure deterministic movement math for character controllers.
//!
//! All functions in this module are stateless, side-effect-free, and safe for
//! headless unit testing and fixed-timestep simulation.

const std = @import("std");
const components = @import("components.zig");

const CharacterProfile = components.CharacterProfile;
const CharacterStance = components.CharacterStance;
const GroundState = components.GroundState;
const MovementIntent = components.MovementIntent;
const RootMotionMode = components.RootMotionMode;

/// Returns true if all three components of `v` are finite (not NaN or Inf).
pub fn isFinite3(v: [3]f32) bool {
    return std.math.isFinite(v[0]) and std.math.isFinite(v[1]) and std.math.isFinite(v[2]);
}

/// Replaces any non-finite component of `v` with `0.0`.
pub fn sanitizeVec3(v: [3]f32) [3]f32 {
    return .{
        if (std.math.isFinite(v[0])) v[0] else 0.0,
        if (std.math.isFinite(v[1])) v[1] else 0.0,
        if (std.math.isFinite(v[2])) v[2] else 0.0,
    };
}

/// Projects `v` onto the horizontal XZ plane and normalizes it, returning `{0, 0, 0}` if degenerate.
pub fn sanitizeHorizontalDir(v: [3]f32) [3]f32 {
    const s = sanitizeVec3(v);
    const len_sq = s[0] * s[0] + s[2] * s[2];
    if (len_sq <= 1e-8) return .{ 0, 0, 0 };
    const inv_len = 1.0 / @sqrt(len_sq);
    return .{ s[0] * inv_len, 0.0, s[2] * inv_len };
}

/// Computes the horizontal speed magnitude `sqrt(vx^2 + vz^2)`.
pub fn horizontalSpeed(v: [3]f32) f32 {
    return @sqrt(v[0] * v[0] + v[2] * v[2]);
}

/// Computes the target horizontal speed for the given profile, intent, and stance.
pub fn targetHorizontalSpeed(profile: CharacterProfile, intent: MovementIntent, stance: CharacterStance) f32 {
    const scale = if (std.math.isFinite(intent.speed_scale))
        std.math.clamp(intent.speed_scale, 0.0, 1.0)
    else
        0.0;
    const base_max = if (stance == .crouching)
        profile.max_walk_speed * 0.5
    else if (intent.run)
        profile.max_run_speed
    else
        profile.max_walk_speed;
    return base_max * scale;
}

/// Integrates horizontal velocity toward `target_vel` using acceleration or braking rates.
pub fn integrateHorizontalVelocity(
    current_vel: [3]f32,
    intent_dir: [3]f32,
    target_speed: f32,
    profile: CharacterProfile,
    grounded: bool,
    dt: f32,
) [3]f32 {
    if (!std.math.isFinite(dt) or dt <= 0.0) return sanitizeVec3(current_vel);
    const cur = sanitizeVec3(current_vel);
    const dir = sanitizeHorizontalDir(intent_dir);
    const has_input = (dir[0] * dir[0] + dir[2] * dir[2]) > 1e-6 and target_speed > 1e-6;

    const target_x = if (has_input) dir[0] * target_speed else 0.0;
    const target_z = if (has_input) dir[2] * target_speed else 0.0;

    const rate = if (grounded)
        (if (has_input) profile.acceleration else profile.braking)
    else
        (if (has_input) profile.air_acceleration else 0.0);

    if (rate <= 0.0) return cur;

    const dx = target_x - cur[0];
    const dz = target_z - cur[2];
    const dist = @sqrt(dx * dx + dz * dz);
    const max_delta = rate * dt;

    if (dist <= max_delta or dist <= 1e-6) {
        return .{ target_x, cur[1], target_z };
    }
    const factor = max_delta / dist;
    return .{
        cur[0] + dx * factor,
        cur[1],
        cur[2] + dz * factor,
    };
}

/// Integrates vertical velocity with gravity and optional jump impulse.
pub fn integrateVerticalVelocity(
    current_vy: f32,
    ground_state: GroundState,
    jump_requested: bool,
    profile: CharacterProfile,
    dt: f32,
) f32 {
    var vy = if (std.math.isFinite(current_vy)) current_vy else 0.0;
    if (!std.math.isFinite(dt) or dt <= 0.0) return vy;

    if (ground_state == .on_ground) {
        if (jump_requested) {
            return profile.jump_speed;
        }
        // Keep slight downward contact velocity on flat/walkable ground.
        return @min(vy, 0.0);
    }

    vy -= profile.gravity * dt;
    return vy;
}

/// Projects velocity to slide down a steep slope when `ground_state == .on_steep_ground`.
pub fn applySlopeSlide(velocity: [3]f32, ground_normal: [3]f32, ground_state: GroundState) [3]f32 {
    if (ground_state != .on_steep_ground) return velocity;
    const n = sanitizeVec3(ground_normal);
    const n_len_sq = n[0] * n[0] + n[1] * n[1] + n[2] * n[2];
    if (n_len_sq <= 1e-6) return velocity;

    const inv_len = 1.0 / @sqrt(n_len_sq);
    const nx = n[0] * inv_len;
    const ny = n[1] * inv_len;
    const nz = n[2] * inv_len;

    // Remove velocity component pushing into the slope surface.
    const vn = velocity[0] * nx + velocity[1] * ny + velocity[2] * nz;
    if (vn < 0.0) {
        return .{
            velocity[0] - vn * nx,
            velocity[1] - vn * ny,
            velocity[2] - vn * nz,
        };
    }
    return velocity;
}

/// Computes the vertical center offset needed to keep the character's feet planted
/// when transitioning between two capsule half-heights.
pub fn crouchCenterOffsetHalfHeight(from_half_height: f32, to_half_height: f32) f32 {
    return to_half_height - from_half_height;
}

/// Computes the vertical center offset needed to keep the character's feet planted
/// when transitioning between `from_stance` and `to_stance`.
pub fn crouchCenterOffset(profile: CharacterProfile, from_stance: CharacterStance, to_stance: CharacterStance) f32 {
    if (from_stance == to_stance) return 0.0;
    const from_h = profile.halfHeightForStance(from_stance);
    const to_h = profile.halfHeightForStance(to_stance);
    // Capsule center sits at (feet_y + radius + half_height), so delta_y = to_h - from_h.
    return crouchCenterOffsetHalfHeight(from_h, to_h);
}

/// Applies root-motion displacement delta (converted to velocity for `dt`) according to `mode`.
pub fn applyRootMotionWithMode(velocity: [3]f32, root_motion_delta: [3]f32, dt: f32, mode: RootMotionMode) [3]f32 {
    if (mode == .disabled) return velocity;
    if (!std.math.isFinite(dt) or dt <= 1e-6) return velocity;
    const delta = sanitizeVec3(root_motion_delta);
    const vx = delta[0] / dt;
    const vy = delta[1] / dt;
    const vz = delta[2] / dt;
    return switch (mode) {
        .disabled => velocity,
        .additive => .{ velocity[0] + vx, velocity[1] + vy, velocity[2] + vz },
        .override_horizontal => .{ vx, velocity[1], vz },
        .override_translation => .{ vx, vy, vz },
    };
}

/// Adds root-motion displacement delta (converted to velocity for `dt`) onto `velocity`.
pub fn applyRootMotion(velocity: [3]f32, root_motion_delta: [3]f32, dt: f32) [3]f32 {
    return applyRootMotionWithMode(velocity, root_motion_delta, dt, .additive);
}

/// Rotates a local-space root-motion displacement `delta` by the character's horizontal `facing`
/// vector (where `-Z` is local forward at yaw = 0) into world-space displacement.
pub fn localToWorldRootMotion(delta: [3]f32, facing: [3]f32) [3]f32 {
    const d = sanitizeVec3(delta);
    const f = updateFacing(.{ 0, 0, -1 }, facing, 0.0, 0.0);
    // Facing is (-sin(yaw), 0, -cos(yaw)), so cos(yaw) = -f[2] and sin(yaw) = -f[0].
    const cos_y = -f[2];
    const sin_y = -f[0];
    return .{
        d[0] * cos_y + d[2] * sin_y,
        d[1],
        -d[0] * sin_y + d[2] * cos_y,
    };
}

/// Updates the normalized horizontal facing vector toward `target` with angular rate limiting.
/// When `turn_speed_rad_s <= 0`, snaps immediately to `target`.
/// Returns `current` unchanged if `target` is degenerate.
pub fn updateFacing(current: [3]f32, target: [3]f32, turn_speed_rad_s: f32, dt: f32) [3]f32 {
    const cur_raw = sanitizeHorizontalDir(current);
    const cur: [3]f32 = if (cur_raw[0] * cur_raw[0] + cur_raw[2] * cur_raw[2] > 1e-6)
        cur_raw
    else
        .{ 0, 0, -1 };

    const tgt = sanitizeHorizontalDir(target);
    if (tgt[0] * tgt[0] + tgt[2] * tgt[2] <= 1e-6) {
        return cur;
    }

    if (!std.math.isFinite(turn_speed_rad_s) or turn_speed_rad_s <= 0.0) {
        return tgt;
    }
    if (!std.math.isFinite(dt) or dt <= 0.0) {
        return cur;
    }

    const cur_yaw = std.math.atan2(-cur[0], -cur[2]);
    const tgt_yaw = std.math.atan2(-tgt[0], -tgt[2]);
    var diff = tgt_yaw - cur_yaw;
    while (diff > std.math.pi) diff -= 2.0 * std.math.pi;
    while (diff < -std.math.pi) diff += 2.0 * std.math.pi;

    const max_step = turn_speed_rad_s * dt;
    if (@abs(diff) <= max_step) {
        return tgt;
    }
    const next_yaw = cur_yaw + (if (diff > 0.0) max_step else -max_step);
    return .{ -@sin(next_yaw), 0.0, -@cos(next_yaw) };
}

/// Rotates a horizontal facing vector around +Y by `yaw_delta` radians.
pub fn rotateFacingYaw(facing: [3]f32, yaw_delta: f32) [3]f32 {
    const cur = updateFacing(.{ 0, 0, -1 }, facing, 0.0, 0.0);
    if (!std.math.isFinite(yaw_delta) or @abs(yaw_delta) <= 1e-6) return cur;
    const yaw = std.math.atan2(-cur[0], -cur[2]) + yaw_delta;
    return .{ -@sin(yaw), 0.0, -@cos(yaw) };
}

/// Converts a normalized horizontal facing vector in XZ to a Y-axis unit quaternion `(x, y, z, w)`.
pub fn facingToQuat(facing: [3]f32) [4]f32 {
    const dir = updateFacing(.{ 0, 0, -1 }, facing, 0.0, 0.0);
    // Forward is -Z at yaw = 0; yaw rotates around +Y.
    const yaw = std.math.atan2(-dir[0], -dir[2]);
    const half = yaw * 0.5;
    return .{ 0.0, @sin(half), 0.0, @cos(half) };
}
