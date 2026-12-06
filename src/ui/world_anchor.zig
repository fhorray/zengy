//! World-space indicator projection helper (3D anchor -> 2D screen coordinates).

const std = @import("std");

/// Projected screen-space result for a 3D world anchor.
pub const ScreenAnchor = struct {
    x: f32 = 0,
    y: f32 = 0,
    depth: f32 = 0,
    visible: bool = false,
};

/// Projects `world_pos` using column-major `view_proj` (`[16]f32`) onto `(viewport_w, viewport_h)`.
/// Sets `visible = false` when behind the camera, outside viewport bounds, or `occluded` is true.
pub fn projectWorldAnchor(
    world_pos: [3]f32,
    view_proj: [16]f32,
    viewport_w: f32,
    viewport_h: f32,
    occluded: bool,
) ScreenAnchor {
    if (occluded or viewport_w <= 0.0 or viewport_h <= 0.0) return .{};

    const wx = world_pos[0];
    const wy = world_pos[1];
    const wz = world_pos[2];

    const cx = view_proj[0] * wx + view_proj[4] * wy + view_proj[8] * wz + view_proj[12];
    const cy = view_proj[1] * wx + view_proj[5] * wy + view_proj[9] * wz + view_proj[13];
    const cz = view_proj[2] * wx + view_proj[6] * wy + view_proj[10] * wz + view_proj[14];
    const cw = view_proj[3] * wx + view_proj[7] * wy + view_proj[11] * wz + view_proj[15];

    if (!std.math.isFinite(cw) or cw <= 1e-5) return .{};

    const ndc_x = cx / cw;
    const ndc_y = cy / cw;
    const ndc_z = cz / cw;

    if (ndc_x < -1.0 or ndc_x > 1.0 or ndc_y < -1.0 or ndc_y > 1.0 or ndc_z < 0.0 or ndc_z > 1.0) {
        return .{};
    }

    const sx = (ndc_x * 0.5 + 0.5) * viewport_w;
    const sy = (0.5 - ndc_y * 0.5) * viewport_h;
    return .{
        .x = sx,
        .y = sy,
        .depth = ndc_z,
        .visible = true,
    };
}
