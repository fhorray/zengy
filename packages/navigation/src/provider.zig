//! Recast/Detour implementation of the backend-neutral navigation service.

const std = @import("std");
const navigation = @import("zengy").navigation;
const zrecast = @import("zrecast");
const bake_mod = @import("bake.zig");

const MeshSlot = struct {
    generation: u32 = 1,
    mesh: ?zrecast.NavMesh = null,
    profile: navigation.AgentProfile = .{},
    revision: u64 = 1,
    obstacles: std.ArrayList(ObstacleEntry) = .empty,
};

const ObstacleEntry = struct {
    handle: navigation.ObstacleHandle,
    shape: navigation.ObstacleShape,
};

/// Owns loaded Detour meshes and exposes the backend-neutral navigation API.
///
/// Queries allocate one Detour node pool per call, so search state is isolated. Mesh mutation
/// and unload must be serialized against queries on that mesh. Detour allocations use its
/// default malloc seam; this provider never changes zrecast's process-wide allocator.
pub const RecastProvider = struct {
    allocator: std.mem.Allocator,
    slots: std.ArrayList(MeshSlot) = .empty,
    next_obstacle_id: u64 = 1,

    /// Initializes an empty provider backed by allocator for Zig-owned bookkeeping.
    pub fn init(allocator: std.mem.Allocator) RecastProvider {
        return .{ .allocator = allocator };
    }

    /// Releases every live navmesh, obstacle record, and provider allocation.
    pub fn deinit(self: *RecastProvider) void {
        for (self.slots.items) |*slot| {
            if (slot.mesh) |mesh| mesh.deinit();
            slot.obstacles.deinit(self.allocator);
        }
        self.slots.deinit(self.allocator);
        self.* = undefined;
    }

    /// Returns a borrowed capability value; this provider must outlive every copy of it.
    pub fn navigationService(self: *RecastProvider) navigation.NavigationService {
        return .{ .context = self, .vtable = &vtable };
    }

    fn fromContext(raw: *anyopaque) *RecastProvider {
        return @ptrCast(@alignCast(raw));
    }

    fn loadMesh(raw: *anyopaque, _: std.mem.Allocator, asset: navigation.MeshAssetView) anyerror!navigation.MeshHandle {
        const self = fromContext(raw);
        if (asset.backend_id != bake_mod.backend_id or asset.backend_version != bake_mod.backend_version) return error.UnsupportedNavigationBackendVersion;
        try asset.agent_profile.validate();
        const mesh = try zrecast.NavMesh.initFromBytes(asset.payload);
        errdefer mesh.deinit();
        for (self.slots.items, 0..) |*slot, index| {
            if (slot.mesh != null) continue;
            slot.mesh = mesh;
            slot.profile = asset.agent_profile;
            bumpRevision(slot);
            return .{ .id = @intCast(index + 1), .generation = slot.generation };
        }
        try self.slots.append(self.allocator, .{ .mesh = mesh, .profile = asset.agent_profile });
        return .{ .id = @intCast(self.slots.items.len), .generation = 1 };
    }

    fn unloadMesh(raw: *anyopaque, handle: navigation.MeshHandle) void {
        const self = fromContext(raw);
        const slot = self.getSlot(handle) orelse return;
        if (slot.mesh) |mesh| mesh.deinit();
        slot.mesh = null;
        slot.obstacles.clearRetainingCapacity();
        slot.generation +%= 1;
        if (slot.generation == 0) slot.generation = 1;
        bumpRevision(slot);
    }

    fn projectPoint(
        raw: *anyopaque,
        handle: navigation.MeshHandle,
        position: navigation.Vec3,
        extents: navigation.Vec3,
        profile: navigation.AgentProfile,
        query_filter: navigation.QueryFilter,
    ) anyerror!navigation.ProjectionResult {
        const self = fromContext(raw);
        const slot = self.getCompatibleSlot(handle, profile) orelse return error.NavigationMeshProfileMismatch;
        var query = try zrecast.NavMeshQuery.init(slot.mesh.?, try nodeCapacity(query_filter.max_nodes));
        defer query.deinit();
        var filter = makeFilter(query_filter);
        const nearest = try query.findNearestPoly(position, extents, &filter);
        return .{ .found = nearest.ref != null, .position = nearest.point };
    }

    fn findPath(
        raw: *anyopaque,
        handle: navigation.MeshHandle,
        start: navigation.Vec3,
        goal: navigation.Vec3,
        profile: navigation.AgentProfile,
        query_filter: navigation.QueryFilter,
        output: []navigation.PathWaypoint,
    ) anyerror!navigation.PathResult {
        const self = fromContext(raw);
        const slot = self.getCompatibleSlot(handle, profile) orelse return error.NavigationMeshProfileMismatch;
        const capacity = try nodeCapacity(query_filter.max_nodes);
        var query = try zrecast.NavMeshQuery.init(slot.mesh.?, capacity);
        defer query.deinit();
        var filter = makeFilter(query_filter);
        const extent = @max(1.0, profile.radius_m * 4);
        const vertical_extent = @max(2.0, profile.height_m * 2);
        const from = try query.findNearestPoly(start, .{ extent, vertical_extent, extent }, &filter);
        const to = try query.findNearestPoly(goal, .{ extent, vertical_extent, extent }, &filter);
        if (from.ref == null or to.ref == null) return unreachablePath(slot.revision);

        const corridor = try self.allocator.alloc(zrecast.PolyRef, capacity);
        defer self.allocator.free(corridor);
        const path = try query.findPath(from.ref.?, to.ref.?, from.point, to.point, &filter, corridor);
        if (path.len == 0) return unreachablePath(slot.revision);
        const end = if (path.partial)
            (try query.closestPointOnPoly(corridor[path.len - 1], to.point)).point
        else
            to.point;
        const corners = try self.allocator.alloc([3]f32, capacity);
        defer self.allocator.free(corners);
        const corner_flags = try self.allocator.alloc(u8, capacity);
        defer self.allocator.free(corner_flags);
        const corner_refs = try self.allocator.alloc(zrecast.PolyRef, capacity);
        defer self.allocator.free(corner_refs);
        const straight = try query.findStraightPath(from.point, end, corridor[0..path.len], .{}, corners, corner_flags, corner_refs);
        if (straight.len == 0) return unreachablePath(slot.revision);

        var written: usize = 0;
        var complete = !path.partial and !straight.partial;
        var segment_start = from.point;
        const mesh = slot.mesh.?;
        for (corners[0..straight.len], 0..) |corner, corner_index| {
            if (!samePoint(segment_start, corner)) {
                const detour = try findObstacleDetour(self.allocator, query, &filter, slot.obstacles.items, segment_start, corner, profile);
                if (detour) |point| {
                    if (written == output.len) {
                        complete = false;
                        break;
                    }
                    output[written] = .{ .position = point };
                    written += 1;
                    segment_start = point;
                } else if (segmentBlocked(slot.obstacles.items, segment_start, corner, profile)) {
                    if (written == 0) return unreachablePath(slot.revision);
                    complete = false;
                    break;
                }
            }
            if (written == output.len) {
                complete = false;
                break;
            }
            const off_mesh = corner_flags[corner_index] & zrecast.straightpath_offmesh_connection != 0;
            const user_id = if (off_mesh and corner_refs[corner_index] != 0)
                (try mesh.offMeshConnection(corner_refs[corner_index])).user_id
            else
                0;
            output[written] = .{
                .position = corner,
                .kind = if (off_mesh) .off_mesh_connection else .walk,
                .user_id = user_id,
            };
            written += 1;
            segment_start = corner;
        }
        return .{
            .status = if (complete) .complete else .partial,
            .waypoints_written = written,
            .corridor_polygons = path.len,
            .mesh_revision = slot.revision,
        };
    }

    fn meshRevision(raw: *anyopaque, handle: navigation.MeshHandle) ?u64 {
        const self = fromContext(raw);
        const slot = self.getSlot(handle) orelse return null;
        return slot.revision;
    }

    fn addObstacle(raw: *anyopaque, handle: navigation.MeshHandle, shape: navigation.ObstacleShape) anyerror!navigation.ObstacleHandle {
        const self = fromContext(raw);
        const slot = self.getSlot(handle) orelse return error.InvalidNavigationMeshHandle;
        try validateObstacle(shape);
        const obstacle = navigation.ObstacleHandle{ .id = self.next_obstacle_id, .generation = 1 };
        self.next_obstacle_id +%= 1;
        if (self.next_obstacle_id == 0) self.next_obstacle_id = 1;
        try slot.obstacles.append(self.allocator, .{ .handle = obstacle, .shape = shape });
        bumpRevision(slot);
        return obstacle;
    }

    fn removeObstacle(raw: *anyopaque, handle: navigation.MeshHandle, obstacle: navigation.ObstacleHandle) anyerror!void {
        const self = fromContext(raw);
        const slot = self.getSlot(handle) orelse return error.InvalidNavigationMeshHandle;
        for (slot.obstacles.items, 0..) |entry, index| {
            if (entry.handle.id == obstacle.id and entry.handle.generation == obstacle.generation) {
                _ = slot.obstacles.orderedRemove(index);
                bumpRevision(slot);
                return;
            }
        }
        return error.InvalidNavigationObstacleHandle;
    }

    fn debugMeshEdges(
        raw: *anyopaque,
        handle: navigation.MeshHandle,
        output: []navigation.DebugLineSegment,
    ) anyerror!navigation.DebugGeometryResult {
        const self = fromContext(raw);
        const slot = self.getSlot(handle) orelse return error.InvalidNavigationMeshHandle;
        const mesh = slot.mesh.?;
        var written: usize = 0;

        for (0..mesh.maxTiles()) |tile_index| {
            const tile_ref = try mesh.tileRefAtIndex(@intCast(tile_index));
            if (tile_ref == 0) continue;
            const tile = try mesh.tileInfo(tile_ref);
            if (tile.vert_count <= 0 or tile.poly_count <= 0) continue;

            const vertex_count: usize = @intCast(tile.vert_count);
            const vertices = try self.allocator.alloc([3]f32, vertex_count);
            defer self.allocator.free(vertices);
            try mesh.tileVerts(tile_ref, 0, vertices);

            const ground_poly_count: usize = @intCast(@max(0, tile.ground_poly_count));
            for (0..ground_poly_count) |poly_index| {
                const poly_ref = try mesh.tilePolyRef(tile_ref, @intCast(poly_index));
                const poly = try mesh.polyInfo(poly_ref);
                if (poly.vert_count < 2 or poly.vert_count > poly.verts.len) return error.InvalidNavigationMeshData;
                for (0..poly.vert_count) |edge_index| {
                    if (written == output.len) return .{ .lines_written = written, .complete = false };
                    const next_index = (edge_index + 1) % poly.vert_count;
                    const start_index = poly.verts[edge_index];
                    const end_index = poly.verts[next_index];
                    if (start_index >= vertices.len or end_index >= vertices.len) return error.InvalidNavigationMeshData;
                    output[written] = .{ .start = vertices[start_index], .end = vertices[end_index] };
                    written += 1;
                }
            }

            const poly_count: usize = @intCast(@max(0, tile.poly_count));
            for (ground_poly_count..poly_count) |poly_index| {
                const poly_ref = try mesh.tilePolyRef(tile_ref, @intCast(poly_index));
                const connection = try mesh.offMeshConnection(poly_ref);
                if (written == output.len) return .{ .lines_written = written, .complete = false };
                output[written] = .{ .start = connection.start, .end = connection.end };
                written += 1;
            }
        }
        return .{ .lines_written = written, .complete = true };
    }

    fn getSlot(self: *RecastProvider, handle: navigation.MeshHandle) ?*MeshSlot {
        if (handle.id == 0) return null;
        const index = std.math.cast(usize, handle.id) orelse return null;
        if (index > self.slots.items.len) return null;
        const slot = &self.slots.items[index - 1];
        if (slot.generation != handle.generation or slot.mesh == null) return null;
        return slot;
    }

    fn getCompatibleSlot(self: *RecastProvider, handle: navigation.MeshHandle, profile: navigation.AgentProfile) ?*MeshSlot {
        const slot = self.getSlot(handle) orelse return null;
        if (!sameProfile(slot.profile, profile)) return null;
        return slot;
    }
};

const vtable = navigation.NavigationVTable{
    .backend_id = bake_mod.backend_id,
    .backend_version = bake_mod.backend_version,
    .load_mesh = RecastProvider.loadMesh,
    .unload_mesh = RecastProvider.unloadMesh,
    .project_point = RecastProvider.projectPoint,
    .find_path = RecastProvider.findPath,
    .mesh_revision = RecastProvider.meshRevision,
    .add_obstacle = RecastProvider.addObstacle,
    .remove_obstacle = RecastProvider.removeObstacle,
    .debug_mesh_edges = RecastProvider.debugMeshEdges,
};

fn nodeCapacity(max_nodes: u32) !u32 {
    if (max_nodes < 4 or max_nodes > 65_535) return error.InvalidNavigationQuery;
    return max_nodes;
}

fn makeFilter(settings: navigation.QueryFilter) zrecast.Filter {
    var filter = zrecast.defaultFilter();
    filter.include_flags = settings.include_flags;
    filter.exclude_flags = settings.exclude_flags;
    if (settings.area_costs) |costs| filter.area_cost = costs;
    return filter;
}

fn unreachablePath(revision: u64) navigation.PathResult {
    return .{ .status = .unreachable_path, .mesh_revision = revision };
}

fn sameProfile(a: navigation.AgentProfile, b: navigation.AgentProfile) bool {
    return @as(u32, @bitCast(a.radius_m)) == @as(u32, @bitCast(b.radius_m)) and
        @as(u32, @bitCast(a.height_m)) == @as(u32, @bitCast(b.height_m)) and
        @as(u32, @bitCast(a.max_climb_m)) == @as(u32, @bitCast(b.max_climb_m)) and
        @as(u32, @bitCast(a.max_slope_degrees)) == @as(u32, @bitCast(b.max_slope_degrees));
}

fn samePoint(a: [3]f32, b: [3]f32) bool {
    const dx = a[0] - b[0];
    const dy = a[1] - b[1];
    const dz = a[2] - b[2];
    return dx * dx + dy * dy + dz * dz < 1e-8;
}

fn bumpRevision(slot: *MeshSlot) void {
    slot.revision +%= 1;
    if (slot.revision == 0) slot.revision = 1;
}

fn validateObstacle(shape: navigation.ObstacleShape) !void {
    switch (shape) {
        .cylinder => |cylinder| {
            for (cylinder.center) |v| if (!std.math.isFinite(v)) return error.InvalidNavigationObstacle;
            if (!std.math.isFinite(cylinder.radius_m) or cylinder.radius_m <= 0 or !std.math.isFinite(cylinder.height_m) or cylinder.height_m <= 0) return error.InvalidNavigationObstacle;
        },
        .box => |box| {
            for (box.center) |v| if (!std.math.isFinite(v)) return error.InvalidNavigationObstacle;
            for (box.half_extents) |v| if (!std.math.isFinite(v) or v <= 0) return error.InvalidNavigationObstacle;
            if (!std.math.isFinite(box.rotation_y_radians)) return error.InvalidNavigationObstacle;
        },
    }
}

fn segmentBlocked(obstacles: []const ObstacleEntry, start: [3]f32, end: [3]f32, profile: navigation.AgentProfile) bool {
    for (obstacles) |obstacle| {
        switch (obstacle.shape) {
            .cylinder => |cylinder| {
                const bottom = cylinder.center[1] - cylinder.height_m * 0.5;
                const top = cylinder.center[1] + cylinder.height_m * 0.5;
                if (segmentOverlapsHeight(start, end, bottom, top, profile.height_m) and
                    segmentCircleDistanceSquared(start, end, cylinder.center) <= square(cylinder.radius_m + profile.radius_m)) return true;
            },
            .box => |box| {
                const a = rotateIntoBoxLocal(start, box.center, box.rotation_y_radians);
                const b = rotateIntoBoxLocal(end, box.center, box.rotation_y_radians);
                const bottom = box.center[1] - box.half_extents[1];
                const top = box.center[1] + box.half_extents[1];
                if (segmentOverlapsHeight(start, end, bottom, top, profile.height_m) and
                    segmentAabbIntersects(a, b, box.half_extents[0] + profile.radius_m, box.half_extents[2] + profile.radius_m)) return true;
            },
        }
    }
    return false;
}

fn findObstacleDetour(
    allocator: std.mem.Allocator,
    query: zrecast.NavMeshQuery,
    filter: *const zrecast.Filter,
    obstacles: []const ObstacleEntry,
    start: [3]f32,
    end: [3]f32,
    profile: navigation.AgentProfile,
) !?navigation.Vec3 {
    if (!segmentBlocked(obstacles, start, end, profile)) return null;
    const dx = end[0] - start[0];
    const dz = end[2] - start[2];
    const length = @sqrt(dx * dx + dz * dz);
    if (length <= 1e-5) return null;
    const side = [3]f32{ -dz / length, 0, dx / length };
    for (obstacles) |obstacle| {
        const candidates = try bypassCandidates(allocator, obstacle.shape, profile.radius_m, side);
        defer allocator.free(candidates);
        for (candidates) |candidate| {
            const nearest = try query.findNearestPoly(candidate, .{ 2, @max(2, profile.height_m * 2), 2 }, filter);
            if (nearest.ref == null) continue;
            const point = nearest.point;
            if (!segmentBlocked(obstacles, start, point, profile) and
                !segmentBlocked(obstacles, point, end, profile) and
                navRayClear(query, filter, start, point) and navRayClear(query, filter, point, end))
            {
                return point;
            }
        }
    }
    return null;
}

fn segmentOverlapsHeight(start: [3]f32, end: [3]f32, obstacle_bottom: f32, obstacle_top: f32, agent_height: f32) bool {
    const route_bottom = @min(start[1], end[1]);
    const route_top = @max(start[1], end[1]) + agent_height;
    return route_top >= obstacle_bottom and route_bottom <= obstacle_top;
}

fn bypassCandidates(allocator: std.mem.Allocator, shape: navigation.ObstacleShape, radius: f32, side: [3]f32) ![][3]f32 {
    var candidates: std.ArrayList([3]f32) = .empty;
    errdefer candidates.deinit(allocator);
    switch (shape) {
        .cylinder => |cylinder| {
            try appendLateralCandidates(allocator, &candidates, cylinder.center, side, cylinder.radius_m + radius);
        },
        .box => |box| {
            const local_side = rotateIntoBoxLocal(side, .{ 0, 0, 0 }, box.rotation_y_radians);
            const projected_extent = @abs(local_side[0]) * box.half_extents[0] + @abs(local_side[2]) * box.half_extents[2];
            try appendLateralCandidates(allocator, &candidates, box.center, side, projected_extent + radius);
        },
    }
    return candidates.toOwnedSlice(allocator);
}

fn appendLateralCandidates(
    allocator: std.mem.Allocator,
    candidates: *std.ArrayList([3]f32),
    center: [3]f32,
    side: [3]f32,
    base_offset: f32,
) !void {
    for ([3]f32{ 0.25, 0.75, 1.5 }) |margin| {
        const offset = base_offset + margin;
        try candidates.append(allocator, .{ center[0] + side[0] * offset, center[1], center[2] + side[2] * offset });
        try candidates.append(allocator, .{ center[0] - side[0] * offset, center[1], center[2] - side[2] * offset });
    }
}

fn navRayClear(query: zrecast.NavMeshQuery, filter: *const zrecast.Filter, start: [3]f32, end: [3]f32) bool {
    const nearest = query.findNearestPoly(start, .{ 2, 4, 2 }, filter) catch return false;
    const ref = nearest.ref orelse return false;
    const ray = query.raycast(ref, nearest.point, end, filter, .{}, null, null) catch return false;
    return !ray.hit.hit and ray.hit.t >= 1;
}

fn segmentCircleDistanceSquared(a: [3]f32, b: [3]f32, center: [3]f32) f32 {
    const dx = b[0] - a[0];
    const dz = b[2] - a[2];
    const length_sq = dx * dx + dz * dz;
    const t = if (length_sq <= 1e-12) 0 else std.math.clamp(((center[0] - a[0]) * dx + (center[2] - a[2]) * dz) / length_sq, 0, 1);
    const px = a[0] + t * dx - center[0];
    const pz = a[2] + t * dz - center[2];
    return px * px + pz * pz;
}

fn segmentAabbIntersects(a: [3]f32, b: [3]f32, half_x: f32, half_z: f32) bool {
    var low: f32 = 0;
    var high: f32 = 1;
    inline for (.{ .{ a[0], b[0] - a[0], half_x }, .{ a[2], b[2] - a[2], half_z } }) |axis| {
        const origin = axis.@"0";
        const direction = axis.@"1";
        const extent = axis.@"2";
        if (@abs(direction) < 1e-8) {
            if (origin < -extent or origin > extent) return false;
        } else {
            var near = (-extent - origin) / direction;
            var far = (extent - origin) / direction;
            if (near > far) std.mem.swap(f32, &near, &far);
            low = @max(low, near);
            high = @min(high, far);
            if (low > high) return false;
        }
    }
    return true;
}

fn rotateIntoBoxLocal(point: [3]f32, center: [3]f32, angle: f32) [3]f32 {
    const x = point[0] - center[0];
    const z = point[2] - center[2];
    const c = @cos(angle);
    const s = @sin(angle);
    return .{ x * c - z * s, point[1] - center[1], x * s + z * c };
}

fn square(value: f32) f32 {
    return value * value;
}
