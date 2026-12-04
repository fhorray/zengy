//! Spatial query descriptors, filters, and zero-allocation result types.

const engine = @import("engine");
const components = @import("../components.zig");

/// Filter applied to spatial queries (`raycast`, `raycastAll`, `shapeCast`, `overlapSphere`).
pub const QueryFilter = struct {
    /// Optional entity ignored by the query (e.g., the casting player/projectile).
    exclude_entity: ?engine.EntityHandle = null,
    /// Bitmask of collision layers eligible to match.
    layers: u32 = 0xFFFF_FFFF,
    /// When false, colliders marked `Sensor` are ignored by the query.
    include_sensors: bool = false,
};

/// Parameters for a world-space raycast query against physics colliders.
pub const RaycastDesc = struct {
    origin: [3]f32,
    direction: [3]f32,
    max_distance: f32,
    filter: QueryFilter = .{},
};

/// Closest or individual hit returned by raycast queries.
pub const RaycastHit = struct {
    entity: engine.EntityHandle,
    collider_entity: engine.EntityHandle = .{ .index = 0, .generation = 0 },
    distance: f32,
    point: [3]f32,
    normal: [3]f32,
};

/// Summary returned by `raycastAll` using a caller-provided hit buffer.
pub const RaycastAllResult = struct {
    /// Number of hits written into the caller slice.
    count: usize,
    /// True when the backend found more hits than fit into the caller slice.
    truncated: bool,
};

/// Parameters for a swept shape cast query.
pub const ShapeCastDesc = struct {
    shape: components.ColliderShape,
    origin: [3]f32,
    rotation: [4]f32 = .{ 0, 0, 0, 1 },
    direction: [3]f32,
    max_distance: f32,
    filter: QueryFilter = .{},
};

/// Hit returned by a swept shape cast query.
pub const ShapeCastHit = struct {
    entity: engine.EntityHandle,
    distance: f32,
    point: [3]f32,
    normal: [3]f32,
};

/// Summary returned by volumetric overlap queries using a caller-provided entity buffer.
pub const OverlapResult = struct {
    /// Number of overlapping entities written into the caller slice.
    count: usize,
    /// True when more entities overlapped than fit into the caller slice.
    truncated: bool,
};
