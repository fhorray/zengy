//! Central descriptor and runtime operation validation for the Physics Core.
//!
//! Ensures all backends receive finite, sane inputs at both creation and runtime
//! boundaries rather than relying on backend-specific clamping or undefined behavior.

const std = @import("std");
const capabilities = @import("capabilities.zig");
const components = @import("components.zig");
const config_mod = @import("config.zig");
const queries = @import("queries/queries.zig");
const interface = @import("backend/interface.zig");

fn isFiniteVec3(v: [3]f32) bool {
    return std.math.isFinite(v[0]) and std.math.isFinite(v[1]) and std.math.isFinite(v[2]);
}

fn isValidQuat(q: [4]f32) bool {
    if (!std.math.isFinite(q[0]) or !std.math.isFinite(q[1]) or
        !std.math.isFinite(q[2]) or !std.math.isFinite(q[3])) return false;
    const len = @sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
    return len > 1e-4 and len < 100.0;
}

/// Validates a `PhysicsConfig` before stepping or initializing a backend.
pub fn validateConfig(cfg: config_mod.PhysicsConfig) capabilities.PhysicsError!void {
    if (!isFiniteVec3(cfg.gravity)) return error.InvalidDescriptor;
    if (cfg.simulation_substeps == 0 or cfg.simulation_substeps > 32) return error.InvalidDescriptor;
    if (cfg.max_bodies == 0 or cfg.max_body_pairs == 0 or cfg.max_contact_constraints == 0) {
        return error.InvalidDescriptor;
    }
}

/// Validates a simulation timestep `dt`.
pub fn validateDt(dt: f32) capabilities.PhysicsError!void {
    if (!std.math.isFinite(dt) or dt < 0.0 or dt > 1.0) return error.InvalidDescriptor;
}

/// Validates a `BodyPose` (finite position and valid non-zero quaternion).
pub fn validatePose(pose: interface.BodyPose) capabilities.PhysicsError!void {
    if (!isFiniteVec3(pose.pos)) return error.InvalidDescriptor;
    if (!isValidQuat(pose.rot)) return error.InvalidDescriptor;
}

/// Validates a `Velocity` (finite linear and angular components).
pub fn validateVelocity(vel: components.Velocity) capabilities.PhysicsError!void {
    if (!isFiniteVec3(vel.linear) or !isFiniteVec3(vel.angular)) return error.InvalidDescriptor;
}

/// Validates a pair of 3D force/torque or impulse/angular-impulse vectors.
pub fn validateVec3Pair(a: [3]f32, b: [3]f32) capabilities.PhysicsError!void {
    if (!isFiniteVec3(a) or !isFiniteVec3(b)) return error.InvalidDescriptor;
}

/// Validates a `ColliderShape`.
pub fn validateShape(shape: components.ColliderShape) capabilities.PhysicsError!void {
    switch (shape) {
        .box => |b| {
            if (!std.math.isFinite(b.half_x) or !std.math.isFinite(b.half_y) or !std.math.isFinite(b.half_z)) {
                return error.InvalidDescriptor;
            }
            if (b.half_x <= 0 or b.half_y <= 0 or b.half_z <= 0) return error.InvalidDescriptor;
        },
        .sphere => |s| {
            if (!std.math.isFinite(s.radius) or s.radius <= 0) return error.InvalidDescriptor;
        },
        .capsule => |c| {
            if (!std.math.isFinite(c.radius) or !std.math.isFinite(c.half_height)) return error.InvalidDescriptor;
            if (c.radius <= 0 or c.half_height <= 0) return error.InvalidDescriptor;
        },
    }
}

/// Validates a `ColliderDesc`.
pub fn validateColliderDesc(desc: interface.ColliderDesc) capabilities.PhysicsError!void {
    try validateShape(desc.shape);
    if (!isFiniteVec3(desc.local_translation)) return error.InvalidDescriptor;
    if (!isValidQuat(desc.local_rotation)) return error.InvalidDescriptor;
    if (!std.math.isFinite(desc.material.friction) or desc.material.friction < 0) return error.InvalidDescriptor;
    if (!std.math.isFinite(desc.material.restitution) or desc.material.restitution < 0) return error.InvalidDescriptor;
}

/// Validates a `ColliderUpdate`.
pub fn validateColliderUpdate(update: interface.ColliderUpdate) capabilities.PhysicsError!void {
    if (update.shape) |s| try validateShape(s);
    if (!isFiniteVec3(update.local_translation)) return error.InvalidDescriptor;
    if (!isValidQuat(update.local_rotation)) return error.InvalidDescriptor;
    if (!std.math.isFinite(update.material.friction) or update.material.friction < 0) return error.InvalidDescriptor;
    if (!std.math.isFinite(update.material.restitution) or update.material.restitution < 0) return error.InvalidDescriptor;
}

/// Validates a `BodyDesc` before forwarding it to a physics backend.
pub fn validateBodyDesc(desc: interface.BodyDesc) capabilities.PhysicsError!void {
    try validatePose(desc.pose);
    if (!std.math.isFinite(desc.body.linear_damping) or desc.body.linear_damping < 0) return error.InvalidDescriptor;
    if (!std.math.isFinite(desc.body.angular_damping) or desc.body.angular_damping < 0) return error.InvalidDescriptor;
    if (!std.math.isFinite(desc.mass_properties.mass) or desc.mass_properties.mass <= 0) return error.InvalidDescriptor;
    if (!isFiniteVec3(desc.mass_properties.center_of_mass)) return error.InvalidDescriptor;
    if (!std.math.isFinite(desc.gravity_scale.scale)) return error.InvalidDescriptor;
    if (desc.initial_collider) |ic| try validateColliderDesc(ic);
}

/// Validates a `BodyUpdate` before forwarding it to a physics backend.
pub fn validateBodyUpdate(update: interface.BodyUpdate) capabilities.PhysicsError!void {
    if (!std.math.isFinite(update.linear_damping) or update.linear_damping < 0) return error.InvalidDescriptor;
    if (!std.math.isFinite(update.angular_damping) or update.angular_damping < 0) return error.InvalidDescriptor;
    if (!std.math.isFinite(update.mass_properties.mass) or update.mass_properties.mass <= 0) return error.InvalidDescriptor;
    if (!isFiniteVec3(update.mass_properties.center_of_mass)) return error.InvalidDescriptor;
    if (!std.math.isFinite(update.gravity_scale)) return error.InvalidDescriptor;
}

/// Validates a `RaycastDesc`.
pub fn validateRaycastDesc(desc: queries.RaycastDesc) capabilities.PhysicsError!void {
    if (!isFiniteVec3(desc.origin) or !isFiniteVec3(desc.direction)) return error.InvalidDescriptor;
    if (!std.math.isFinite(desc.max_distance) or desc.max_distance < 0) return error.InvalidDescriptor;
    const d2 = desc.direction[0] * desc.direction[0] +
        desc.direction[1] * desc.direction[1] +
        desc.direction[2] * desc.direction[2];
    if (d2 <= 1e-10) return error.InvalidDescriptor;
}

/// Validates center and radius for volumetric overlap queries.
pub fn validateOverlapSphere(center: [3]f32, radius: f32) capabilities.PhysicsError!void {
    if (!isFiniteVec3(center)) return error.InvalidDescriptor;
    if (!std.math.isFinite(radius) or radius < 0) return error.InvalidDescriptor;
}
