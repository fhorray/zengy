//! Grounding transition detection and moving-platform velocity compensation.

const std = @import("std");
const engine = @import("engine");
const components = @import("components.zig");

const CharacterEvent = components.CharacterEvent;
const CharacterMovementState = components.CharacterMovementState;

/// Maximum number of edge-triggered events that can be emitted for one character in a single tick.
pub const max_events_per_tick = 4;

/// Detects edge-triggered state transitions between `prev` and `next` and writes them into `out_buf`.
/// Returns the slice of emitted events.
pub fn detectTransitions(
    entity: engine.EntityHandle,
    prev: CharacterMovementState,
    next: CharacterMovementState,
    out_buf: *[max_events_per_tick]CharacterEvent,
) []CharacterEvent {
    var count: usize = 0;

    if (!prev.grounded and next.grounded) {
        out_buf[count] = .{
            .entity = entity,
            .kind = .landed,
            .stance = next.stance,
        };
        count += 1;
    } else if (prev.grounded and !next.grounded) {
        out_buf[count] = .{
            .entity = entity,
            .kind = .left_ground,
            .stance = next.stance,
        };
        count += 1;
    }

    if (!prev.blocked and next.blocked) {
        out_buf[count] = .{
            .entity = entity,
            .kind = .blocked,
            .stance = next.stance,
        };
        count += 1;
    }

    if (prev.stance != next.stance) {
        out_buf[count] = .{
            .entity = entity,
            .kind = .stance_changed,
            .stance = next.stance,
        };
        count += 1;
    }

    return out_buf[0..count];
}

/// Removes the previous tick's ground velocity from `world_velocity` so that character
/// movement math operates in ground-relative space without double-applying platform velocity.
pub fn toGroundRelativeVelocity(world_velocity: [3]f32, prev_grounded: bool, prev_ground_velocity: [3]f32) [3]f32 {
    if (!prev_grounded) return world_velocity;
    return .{
        world_velocity[0] - prev_ground_velocity[0],
        world_velocity[1] - prev_ground_velocity[1],
        world_velocity[2] - prev_ground_velocity[2],
    };
}

/// Re-applies the current ground velocity to `relative_velocity` before sending the final
/// world-space velocity to the character backend.
pub fn toWorldVelocity(relative_velocity: [3]f32, grounded: bool, ground_velocity: [3]f32) [3]f32 {
    if (!grounded) return relative_velocity;
    return .{
        relative_velocity[0] + ground_velocity[0],
        relative_velocity[1] + ground_velocity[1],
        relative_velocity[2] + ground_velocity[2],
    };
}
