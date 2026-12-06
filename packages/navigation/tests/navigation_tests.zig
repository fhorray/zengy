//! End-to-end tests for cooking, the provider contract, obstacles, and bounded agent steering.

const std = @import("std");
const zengy = @import("zengy");
const navigation = @import("zengy").navigation;
const navigation_recast = @import("navigation_recast");
const character = @import("character");
const zrecast = @import("zrecast");

fn bakeGround(allocator: std.mem.Allocator, profile: navigation.AgentProfile) ![]u8 {
    const vertices = [_]f32{
        -10, 0, -10,
        10,  0, -10,
        10,  0, 10,
        -10, 0, 10,
    };
    const indices = [_]i32{ 0, 2, 1, 0, 3, 2 };
    return navigation_recast.bake.bake(allocator, .{ .vertices = &vertices, .indices = &indices }, .{
        .agent = profile,
        .cell_size_m = 0.2,
        .cell_height_m = 0.1,
    });
}

test "Recast bake, profile-checked load, projection, complete path, and obstacle revisions" {
    const allocator = std.testing.allocator;
    const profile = navigation.AgentProfile{ .radius_m = 0.35, .height_m = 1.8, .max_climb_m = 0.4, .max_slope_degrees = 45 };
    const cooked = try bakeGround(allocator, profile);
    defer allocator.free(cooked);

    var provider = navigation_recast.RecastProvider.init(allocator);
    defer provider.deinit();
    const service = provider.navigationService();
    const mesh = try service.loadMesh(allocator, cooked);
    defer service.unloadMesh(mesh);

    var gizmos = zengy.renderer.gizmos.GizmoService.init(allocator);
    defer gizmos.deinit();
    var debug_edges: [256]navigation.DebugLineSegment = undefined;
    const debug_result = try navigation_recast.debug.drawMesh(service, &gizmos, mesh, &debug_edges);
    try std.testing.expect(debug_result.complete);
    try std.testing.expect(debug_result.lines_written >= 4);
    try std.testing.expectEqual(debug_result.lines_written * 2, gizmos.depth_vertices.items.len);

    const projected = try service.projectPoint(mesh, .{ -8, 1, -8 }, .{ 2, 4, 2 }, profile, .{});
    try std.testing.expect(projected.found);
    try std.testing.expectApproxEqAbs(@as(f32, 0.1), projected.position[1], 0.06);

    var path: [48]navigation.PathWaypoint = undefined;
    const direct = try service.findPath(mesh, .{ -8, 0, -8 }, .{ 8, 0, 8 }, profile, .{}, &path);
    try std.testing.expectEqual(navigation.PathStatus.complete, direct.status);
    try std.testing.expect(direct.waypoints_written >= 2);
    const filtered = try service.findPath(mesh, .{ -8, 0, -8 }, .{ 8, 0, 8 }, profile, .{ .include_flags = 0 }, &path);
    try std.testing.expectEqual(navigation.PathStatus.unreachable_path, filtered.status);

    const revision_before = service.meshRevision(mesh).?;
    const obstacle = try service.addObstacle(mesh, .{ .cylinder = .{
        .center = .{ 0, 0, 0 },
        .radius_m = 1,
        .height_m = 2,
    } });
    try std.testing.expect(service.meshRevision(mesh).? > revision_before);
    const blocked = try service.findPath(mesh, .{ -8, 0, -8 }, .{ 8, 0, 8 }, profile, .{}, &path);
    try std.testing.expect(blocked.status == .complete or blocked.status == .partial);
    var found_detour = false;
    for (path[0..blocked.waypoints_written]) |waypoint| {
        if (@abs(waypoint.position[0]) < 2 and @abs(waypoint.position[2]) > 0.5) found_detour = true;
    }
    try std.testing.expect(found_detour);

    const changed_revision = service.meshRevision(mesh).?;
    try service.removeObstacle(mesh, obstacle);
    try std.testing.expect(service.meshRevision(mesh).? > changed_revision);
    const reopened = try service.findPath(mesh, .{ -8, 0, -8 }, .{ 8, 0, 8 }, profile, .{}, &path);
    try std.testing.expectEqual(navigation.PathStatus.complete, reopened.status);
    try std.testing.expectError(error.NavigationMeshProfileMismatch, service.findPath(mesh, .{ -8, 0, -8 }, .{ 8, 0, 8 }, .{ .radius_m = 0.5 }, .{}, &path));
}

test "navigation agents use AI authority, arrival radius, and the per-tick query budget" {
    const allocator = std.testing.allocator;
    const profile = navigation.AgentProfile{};
    const cooked = try bakeGround(allocator, profile);
    defer allocator.free(cooked);
    var provider = navigation_recast.RecastProvider.init(allocator);
    defer provider.deinit();
    const service = provider.navigationService();
    const mesh = try service.loadMesh(allocator, cooked);
    defer service.unloadMesh(mesh);

    var agents: [100]navigation_recast.agents.NavigationAgent = undefined;
    var intents: [100]character.MovementIntent = undefined;
    for (&agents, &intents, 0..) |*agent, *intent, index| {
        agent.* = .{
            .mesh = mesh,
            .goal = .{ 8, 0, 8 },
            .profile = profile,
            .max_query_nodes = 256,
        };
        intent.* = .{};
        _ = index;
    }
    var remaining: u32 = 20;
    for (&agents, &intents, 0..) |*agent, *intent, index| {
        const position: navigation.Vec3 = .{ -8, 0, @as(f32, @floatFromInt(@as(i32, @intCast(index % 10)) - 5)) * 0.1 };
        try navigation_recast.agents.stepAgent(service, agent, intent, position, 4, 7, &.{}, 1.0 / 30.0, &remaining);
    }
    try std.testing.expectEqual(@as(u32, 0), remaining);
    var waiting_count: usize = 0;
    for (agents) |agent| {
        if (agent.state == .waiting_for_path) waiting_count += 1;
    }
    try std.testing.expectEqual(@as(usize, 80), waiting_count);

    remaining = 20;
    for (&agents, &intents, 0..) |*agent, *intent, index| {
        const position: navigation.Vec3 = .{ -8, 0, @as(f32, @floatFromInt(@as(i32, @intCast(index % 10)) - 5)) * 0.1 };
        try navigation_recast.agents.stepAgent(service, agent, intent, position, 4, 7, &.{}, 1.0 / 30.0, &remaining);
    }
    var ai_count: usize = 0;
    for (&agents, &intents) |agent, intent| {
        if (agent.state == .following) {
            ai_count += 1;
            try std.testing.expectEqual(@backingInt(character.MovementAuthority.ai), intent.authority);
            try std.testing.expect(intent.speed_scale > 0);
        }
    }
    try std.testing.expect(ai_count >= 20);
}

test "stuck agents preserve the timeout across periodic replans" {
    const allocator = std.testing.allocator;
    const profile = navigation.AgentProfile{};
    const cooked = try bakeGround(allocator, profile);
    defer allocator.free(cooked);
    var provider = navigation_recast.RecastProvider.init(allocator);
    defer provider.deinit();
    const service = provider.navigationService();
    const mesh = try service.loadMesh(allocator, cooked);
    defer service.unloadMesh(mesh);

    var agent = navigation_recast.NavigationAgent{
        .mesh = mesh,
        .goal = .{ 8, 0, 8 },
        .profile = profile,
        .replan_interval_s = 0.05,
        .stuck_timeout_s = 0.2,
    };
    var intent: character.MovementIntent = .{};
    var saw_stuck = false;
    for (0..90) |_| {
        var budget: u32 = 1;
        try navigation_recast.agents.stepAgent(service, &agent, &intent, .{ -8, 0, -8 }, 4, 7, &.{}, 1.0 / 30.0, &budget);
        saw_stuck = saw_stuck or agent.state == .stuck;
    }
    try std.testing.expect(saw_stuck);
}

test "cooked agent radius rejects a passage too narrow for its clearance" {
    const allocator = std.testing.allocator;
    const vertices = [_]f32{
        -6, 0, -4,
        -1, 0, -4,
        -1, 0, 4,
        -6, 0, 4,
        -1, 0, -0.55,
        1,  0, -0.55,
        1,  0, 0.55,
        -1, 0, 0.55,
        1,  0, -4,
        6,  0, -4,
        6,  0, 4,
        1,  0, 4,
    };
    const indices = [_]i32{
        0, 2,  1, 0, 3,  2,
        4, 6,  5, 4, 7,  6,
        8, 10, 9, 8, 11, 10,
    };
    const soup = navigation_recast.bake.TriangleSoup{ .vertices = &vertices, .indices = &indices };
    const narrow_profile = navigation.AgentProfile{ .radius_m = 0.2 };
    const wide_profile = navigation.AgentProfile{ .radius_m = 0.65 };
    const narrow = try navigation_recast.bake.bake(allocator, soup, .{ .agent = narrow_profile, .cell_size_m = 0.1 });
    defer allocator.free(narrow);
    const wide = try navigation_recast.bake.bake(allocator, soup, .{ .agent = wide_profile, .cell_size_m = 0.1 });
    defer allocator.free(wide);

    var provider = navigation_recast.RecastProvider.init(allocator);
    defer provider.deinit();
    const service = provider.navigationService();
    const narrow_mesh = try service.loadMesh(allocator, narrow);
    defer service.unloadMesh(narrow_mesh);
    const wide_mesh = try service.loadMesh(allocator, wide);
    defer service.unloadMesh(wide_mesh);

    var route_points: [48]navigation.PathWaypoint = undefined;
    const narrow_route = try service.findPath(narrow_mesh, .{ -4, 0, 0 }, .{ 4, 0, 0 }, narrow_profile, .{}, &route_points);
    const wide_route = try service.findPath(wide_mesh, .{ -4, 0, 0 }, .{ 4, 0, 0 }, wide_profile, .{}, &route_points);
    try std.testing.expectEqual(navigation.PathStatus.complete, narrow_route.status);
    try std.testing.expect(wide_route.status != .complete);
}

test "bake slope limits reject steep ground and preserve walkable ramps" {
    const allocator = std.testing.allocator;
    const vertices = [_]f32{
        -5, -2.8867513, -3,
        5,  2.8867513,  -3,
        5,  2.8867513,  3,
        -5, -2.8867513, 3,
    };
    const indices = [_]i32{ 0, 2, 1, 0, 3, 2 };
    const soup = navigation_recast.bake.TriangleSoup{ .vertices = &vertices, .indices = &indices };
    try std.testing.expectError(error.EmptyResult, navigation_recast.bake.bake(allocator, soup, .{
        .agent = .{ .max_slope_degrees = 20 },
        .cell_size_m = 0.1,
    }));

    const profile = navigation.AgentProfile{ .max_slope_degrees = 40 };
    const cooked = try navigation_recast.bake.bake(allocator, soup, .{ .agent = profile, .cell_size_m = 0.1 });
    defer allocator.free(cooked);
    var provider = navigation_recast.RecastProvider.init(allocator);
    defer provider.deinit();
    const service = provider.navigationService();
    const mesh = try service.loadMesh(allocator, cooked);
    defer service.unloadMesh(mesh);
    var route_points: [48]navigation.PathWaypoint = undefined;
    const route = try service.findPath(mesh, .{ -4, -2.309401, 0 }, .{ 4, 2.309401, 0 }, profile, .{}, &route_points);
    try std.testing.expectEqual(navigation.PathStatus.complete, route.status);
}

test "invalid query bounds and malformed geometry fail before Detour" {
    const allocator = std.testing.allocator;
    try std.testing.expectError(error.InvalidTriangleSoup, navigation_recast.bake.bake(allocator, .{
        .vertices = &.{ 0, 0, 0 },
        .indices = &.{ 0, 1, 2 },
    }, .{}));

    const cooked = try bakeGround(allocator, .{});
    defer allocator.free(cooked);
    var provider = navigation_recast.RecastProvider.init(allocator);
    defer provider.deinit();
    const service = provider.navigationService();
    const mesh = try service.loadMesh(allocator, cooked);
    defer service.unloadMesh(mesh);
    var path: [4]navigation.PathWaypoint = undefined;
    try std.testing.expectError(error.InvalidNavigationQuery, service.findPath(mesh, .{ 0, 0, 0 }, .{ 1, 0, 1 }, .{}, .{ .max_nodes = 2 }, &path));
}

test "an unbypassable dynamic barrier blocks a route and removal restores it" {
    const allocator = std.testing.allocator;
    const profile = navigation.AgentProfile{};
    const cooked = try bakeGround(allocator, profile);
    defer allocator.free(cooked);
    var provider = navigation_recast.RecastProvider.init(allocator);
    defer provider.deinit();
    const service = provider.navigationService();
    const mesh = try service.loadMesh(allocator, cooked);
    defer service.unloadMesh(mesh);

    var path: [48]navigation.PathWaypoint = undefined;
    const overpass = try service.addObstacle(mesh, .{ .box = .{
        .center = .{ 0, 5, 0 },
        .half_extents = .{ 1, 0.5, 2 },
    } });
    const underpass = try service.findPath(mesh, .{ -8, 0, 0 }, .{ 8, 0, 0 }, profile, .{}, &path);
    try std.testing.expectEqual(navigation.PathStatus.complete, underpass.status);
    try service.removeObstacle(mesh, overpass);

    const barrier = try service.addObstacle(mesh, .{ .box = .{
        .center = .{ 0, 1, 0 },
        .half_extents = .{ 0.6, 2, 20 },
    } });
    const blocked = try service.findPath(mesh, .{ -8, 0, 0 }, .{ 8, 0, 0 }, profile, .{}, &path);
    try std.testing.expect(blocked.status == .unreachable_path or blocked.status == .partial);
    for (path[0..blocked.waypoints_written]) |waypoint| {
        try std.testing.expect(waypoint.position[0] < -0.6);
    }

    try service.removeObstacle(mesh, barrier);
    const reopened = try service.findPath(mesh, .{ -8, 0, 0 }, .{ 8, 0, 0 }, profile, .{}, &path);
    try std.testing.expectEqual(navigation.PathStatus.complete, reopened.status);
}

test "mesh debug extraction reports a full buffer without writing beyond it" {
    const allocator = std.testing.allocator;
    const cooked = try bakeGround(allocator, .{});
    defer allocator.free(cooked);
    var provider = navigation_recast.RecastProvider.init(allocator);
    defer provider.deinit();
    const service = provider.navigationService();
    const mesh = try service.loadMesh(allocator, cooked);
    defer service.unloadMesh(mesh);

    var one_edge: [1]navigation.DebugLineSegment = undefined;
    const result = try service.writeMeshDebugEdges(mesh, &one_edge);
    try std.testing.expectEqual(@as(usize, 1), result.lines_written);
    try std.testing.expect(!result.complete);
}

test "off-mesh links preserve game action ids and pause character intent" {
    const allocator = std.testing.allocator;
    const profile = navigation.AgentProfile{};
    const vertices = [_]f32{
        -5, 0, -2,
        -1, 0, -2,
        -1, 0, 2,
        -5, 0, 2,
        1,  0, -2,
        5,  0, -2,
        5,  0, 2,
        1,  0, 2,
    };
    const indices = [_]i32{ 0, 2, 1, 0, 3, 2, 4, 6, 5, 4, 7, 6 };
    const links = [_]zrecast.OffMeshConnection{.{
        .start = .{ -1, 0, 0 },
        .end = .{ 1, 0, 0 },
        .radius = 0.8,
        .area = zrecast.area_walkable,
        .flags = zrecast.poly_flag_walkable,
        .bidirectional = 1,
        .user_id = 0xCAFE,
    }};
    const cooked = try navigation_recast.bake.bakeWithAuthoring(allocator, .{
        .vertices = &vertices,
        .indices = &indices,
    }, .{ .agent = profile }, .{ .off_mesh_connections = &links });
    defer allocator.free(cooked);

    var provider = navigation_recast.RecastProvider.init(allocator);
    defer provider.deinit();
    const service = provider.navigationService();
    const mesh = try service.loadMesh(allocator, cooked);
    defer service.unloadMesh(mesh);

    var waypoints: [48]navigation.PathWaypoint = undefined;
    const route = try service.findPath(mesh, .{ -4, 0, 0 }, .{ 4, 0, 0 }, profile, .{}, &waypoints);
    try std.testing.expectEqual(navigation.PathStatus.complete, route.status);
    var link_index: ?usize = null;
    for (waypoints[0..route.waypoints_written], 0..) |waypoint, index| {
        if (waypoint.kind == .off_mesh_connection and waypoint.user_id == 0xCAFE) link_index = index;
    }
    try std.testing.expect(link_index != null);

    var agent = navigation_recast.NavigationAgent{ .mesh = mesh, .goal = .{ 4, 0, 0 }, .profile = profile };
    @memcpy(agent.waypoints[0..route.waypoints_written], waypoints[0..route.waypoints_written]);
    agent.waypoint_count = @intCast(route.waypoints_written);
    agent.waypoint_cursor = @intCast(link_index.?);
    agent.state = .following;
    agent.path_status = route.status;
    agent.observed_mesh_revision = route.mesh_revision;
    agent.previous_goal = .{ 4, 0, 0 };
    agent.had_previous_goal = true;
    agent.seconds_until_replan = 1;
    var intent: character.MovementIntent = .{};
    var remaining_queries: u32 = 0;
    const link_point = waypoints[link_index.?].position;
    try navigation_recast.agents.stepAgent(service, &agent, &intent, link_point, 4, 7, &.{}, 1.0 / 30.0, &remaining_queries);
    try std.testing.expectEqual(navigation_recast.AgentState.traversing_link, agent.state);
    try std.testing.expectEqual(@as(?u32, 0xCAFE), agent.active_off_mesh_link);
    try std.testing.expectEqual(@as(f32, 0), intent.direction[0]);
    try std.testing.expectError(error.NoMatchingOffMeshAction, navigation_recast.agents.completeOffMeshLink(&agent, 1));
    try navigation_recast.agents.completeOffMeshLink(&agent, 0xCAFE);
    try std.testing.expectEqual(navigation_recast.AgentState.following, agent.state);
    try std.testing.expect(agent.waypoint_cursor > link_index.?);
}
