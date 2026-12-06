//! Bounded navmesh extraction and immediate-mode navigation overlays.

const navigation = @import("zengy").navigation;
const gizmos = @import("zengy").renderer.gizmos;
const agents = @import("agents.zig");

/// Copies mesh boundary edges to `output` and queues the written segments in the gizmo service.
/// The caller owns reusable scratch storage; a full slice returns `complete = false`.
pub fn drawMesh(
    service: navigation.NavigationService,
    gizmo_service: *gizmos.GizmoService,
    mesh: navigation.MeshHandle,
    output: []navigation.DebugLineSegment,
) !navigation.DebugGeometryResult {
    const result = try service.writeMeshDebugEdges(mesh, output);
    for (output[0..result.lines_written]) |line| {
        gizmo_service.line(.{ line.start[0], line.start[1] + 0.025, line.start[2] }, .{ line.end[0], line.end[1] + 0.025, line.end[2] }, .{ 0.2, 0.85, 0.35, 0.9 });
    }
    return result;
}

/// Queues a route with distinct styling for off-mesh actions and partial results.
pub fn drawPath(
    gizmo_service: *gizmos.GizmoService,
    waypoints: []const navigation.PathWaypoint,
    status: navigation.PathStatus,
) void {
    const color: [4]f32 = switch (status) {
        .complete => .{ 0.2, 0.65, 1, 1 },
        .partial => .{ 1, 0.65, 0.1, 1 },
        .unreachable_path => .{ 1, 0.15, 0.15, 1 },
    };
    for (waypoints, 0..) |waypoint, index| {
        const point = [3]f32{ waypoint.position[0], waypoint.position[1] + 0.08, waypoint.position[2] };
        gizmo_service.cross(point, 0.12, color);
        if (index == 0) continue;
        const previous = waypoints[index - 1];
        const start = [3]f32{ previous.position[0], previous.position[1] + 0.08, previous.position[2] };
        if (waypoint.kind == .off_mesh_connection) {
            gizmo_service.lineXray(start, point, .{ 0.1, 0.9, 1, 1 });
        } else {
            gizmo_service.line(start, point, color);
        }
    }
}

/// Draws one agent's clearance radius, remaining path, and goal using its published state.
pub fn drawAgent(gizmo_service: *gizmos.GizmoService, position: navigation.Vec3, agent: *const agents.NavigationAgent) void {
    const color: [4]f32 = switch (agent.state) {
        .idle => .{ 0.65, 0.65, 0.65, 1 },
        .waiting_for_path => .{ 0.2, 0.7, 1, 1 },
        .following => .{ 0.2, 1, 0.35, 1 },
        .traversing_link => .{ 0.1, 0.9, 1, 1 },
        .arrived => .{ 1, 0.9, 0.15, 1 },
        .blocked, .stuck => .{ 1, 0.2, 0.15, 1 },
        .invalid_mesh => .{ 0.9, 0.2, 1, 1 },
    };
    const center = [3]f32{ position[0], position[1] + 0.04, position[2] };
    gizmo_service.circle(center, .{ 0, 1, 0 }, agent.profile.radius_m, 16, color);
    const cursor = @min(agent.waypoint_cursor, agent.waypoint_count);
    drawPath(gizmo_service, agent.waypoints[cursor..agent.waypoint_count], agent.path_status);
    if (agent.goal) |goal| gizmo_service.cross(.{ goal[0], goal[1] + 0.1, goal[2] }, 0.2, color);
}

test "agent debug overlay writes headless gizmo geometry" {
    const testing = @import("std").testing;
    var gizmo_service = gizmos.GizmoService.init(testing.allocator);
    defer gizmo_service.deinit();
    const route = [_]navigation.PathWaypoint{
        .{ .position = .{ 0, 0, 0 } },
        .{ .position = .{ 2, 0, 0 }, .kind = .off_mesh_connection, .user_id = 7 },
    };

    drawPath(&gizmo_service, &route, .partial);
    var agent = agents.NavigationAgent{ .goal = .{ 3, 0, 0 }, .state = .blocked };
    drawAgent(&gizmo_service, .{ 0, 0.9, 0 }, &agent);

    try testing.expect(gizmo_service.depth_vertices.items.len >= 4);
    try testing.expect(gizmo_service.xray_vertices.items.len >= 2);
}
