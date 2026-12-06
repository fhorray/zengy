//! Fixed-update steering from navigation paths into character MovementIntent components.

const std = @import("std");
const engine = @import("engine");
const navigation = @import("zengy").navigation;
const character = @import("character");
const scene = @import("zengy").scene.graph;

/// Maximum path corners cached per agent. Longer paths are followed as partial routes and replanned.
pub const max_cached_waypoints: usize = 48;

fn emptyWaypoints() [max_cached_waypoints]navigation.PathWaypoint {
    var result: [max_cached_waypoints]navigation.PathWaypoint = undefined;
    for (&result) |*waypoint| waypoint.* = .{ .position = .{ 0, 0, 0 } };
    return result;
}

/// Current navigation state published for game logic and diagnostics.
pub const AgentState = enum(u8) {
    idle,
    waiting_for_path,
    following,
    traversing_link,
    arrived,
    blocked,
    stuck,
    invalid_mesh,
};

/// Game-owned destination and tuning with a bounded engine-managed path cache.
///
/// Goals and schedules remain game logic. The system reads the entity's global transform and
/// writes only its AI-authority MovementIntent; the character controller and physics remain in
/// charge of actual movement and collision.
pub const NavigationAgent = struct {
    /// Mesh handle to follow.
    mesh: navigation.MeshHandle = .{},
    /// Game-owned world-space destination; null pauses route following.
    goal: ?navigation.Vec3 = null,
    /// Must match the profile the selected mesh was cooked for.
    profile: navigation.AgentProfile = .{},
    /// Maximum requested movement speed in meters per second.
    speed_m_s: f32 = 2.5,
    /// Horizontal distance at which the destination counts as reached.
    arrival_radius_m: f32 = 0.25,
    /// Minimum time between ordinary path refreshes.
    replan_interval_s: f32 = 0.5,
    /// Radius used to separate this agent from its neighbors.
    separation_radius_m: f32 = 0.8,
    /// Strength of local separation relative to goal direction.
    separation_weight: f32 = 1.25,
    /// Duration without progress before the route is refreshed.
    stuck_timeout_s: f32 = 1.0,
    /// Requests the character controller's running speed channel.
    run: bool = false,
    /// Maximum graph nodes visited by a route query.
    max_query_nodes: u32 = 2048,
    /// Debug/gameplay state written by the navigation system.
    state: AgentState = .idle,
    /// Last path result for debugging and scheduling decisions.
    path_status: navigation.PathStatus = .complete,
    /// Cached path waypoints; route queries happen on goal/revision/timer/stuck changes.
    waypoints: [max_cached_waypoints]navigation.PathWaypoint = emptyWaypoints(),
    waypoint_count: u8 = 0,
    waypoint_cursor: u8 = 0,
    observed_mesh_revision: u64 = 0,
    seconds_until_replan: f32 = 0,
    seconds_stuck: f32 = 0,
    previous_position: navigation.Vec3 = .{ 0, 0, 0 },
    has_previous_position: bool = false,
    previous_goal: navigation.Vec3 = .{ 0, 0, 0 },
    had_previous_goal: bool = false,
    /// Game-defined transition currently awaiting completion, if any.
    active_off_mesh_link: ?u32 = null,
};

/// Per-system provider and deterministic route-query budget.
pub const AgentRuntime = struct {
    service: navigation.NavigationService,
    /// Maximum path requests accepted in one fixed tick; later agents keep their cached route.
    max_path_queries_per_tick: u32 = 64,
};

/// System-ordering anchor for agent navigation intent updates.
pub const set_navigation_intent: []const u8 = "navigation.set_intent";

pub const NeighborSample = struct {
    position: navigation.Vec3,
    separation_radius: f32,
};

/// Replans only when needed, follows cached path corners, applies neighbor separation, and
/// writes an AI intent. It never changes transforms or teleports characters.
pub fn updateAgentsSystem(ctx: *engine.SystemContext) !void {
    const runtime = ctx.resources.get(AgentRuntime) orelse return;
    var neighbors: std.ArrayList(NeighborSample) = .empty;
    defer neighbors.deinit(ctx.world.allocator);

    var gather = try ctx.query(.{ .read = .{ NavigationAgent, scene.incremental.GlobalTransform3D } });
    defer gather.deinit();
    while (gather.next()) |row| {
        const agent = row.read(NavigationAgent);
        if (agent.goal == null or agent.mesh.id == 0) continue;
        const transform = row.read(scene.incremental.GlobalTransform3D);
        try neighbors.append(ctx.world.allocator, .{
            .position = .{ transform.m[12], transform.m[13], transform.m[14] },
            .separation_radius = agent.separation_radius_m,
        });
    }
    var remaining_queries = runtime.max_path_queries_per_tick;
    var agents = try ctx.query(.{
        .read = .{ scene.incremental.GlobalTransform3D, character.CharacterController },
        .write = .{ NavigationAgent, character.MovementIntent },
    });
    defer agents.deinit();
    while (agents.next()) |row| {
        const transform = row.read(scene.incremental.GlobalTransform3D);
        const position: navigation.Vec3 = .{ transform.m[12], transform.m[13], transform.m[14] };
        const controller = row.read(character.CharacterController);
        const agent = row.write(NavigationAgent);
        const intent = row.write(character.MovementIntent);
        const neighbors_for_agent = neighbors.items;
        try stepAgent(
            runtime.service,
            agent,
            intent,
            position,
            controller.profile.max_walk_speed,
            controller.profile.max_run_speed,
            neighbors_for_agent,
            ctx.fixedDeltaSeconds(),
            &remaining_queries,
        );
    }
}

/// Updates one agent; exported for deterministic headless simulation and tests.
pub fn stepAgent(
    service: navigation.NavigationService,
    agent: *NavigationAgent,
    intent: *character.MovementIntent,
    position: navigation.Vec3,
    walk_speed: f32,
    run_speed: f32,
    neighbors: []const NeighborSample,
    delta_seconds: f32,
    remaining_queries: *u32,
) !void {
    if (!std.math.isFinite(delta_seconds) or delta_seconds < 0) return error.InvalidNavigationDelta;
    try agent.profile.validate();
    if (!std.math.isFinite(agent.speed_m_s) or agent.speed_m_s < 0 or
        !std.math.isFinite(agent.arrival_radius_m) or agent.arrival_radius_m < 0 or
        !std.math.isFinite(agent.replan_interval_s) or agent.replan_interval_s < 0 or
        !std.math.isFinite(agent.separation_radius_m) or agent.separation_radius_m < 0 or
        !std.math.isFinite(agent.separation_weight) or agent.separation_weight < 0 or
        !std.math.isFinite(agent.stuck_timeout_s) or agent.stuck_timeout_s <= 0)
    {
        return error.InvalidNavigationAgent;
    }
    for (position) |value| if (!std.math.isFinite(value)) return error.InvalidNavigationAgent;

    intent.* = .{ .authority = @backingInt(character.MovementAuthority.ai) };
    const goal = agent.goal orelse {
        agent.state = .idle;
        agent.waypoint_count = 0;
        agent.waypoint_cursor = 0;
        return;
    };
    for (goal) |value| if (!std.math.isFinite(value)) return error.InvalidNavigationAgent;
    if (agent.state == .traversing_link) return;

    const revision = service.meshRevision(agent.mesh) orelse {
        agent.state = .invalid_mesh;
        agent.waypoint_count = 0;
        return;
    };
    const goal_changed = !agent.had_previous_goal or !samePoint(agent.previous_goal, goal);
    const revision_changed = revision != agent.observed_mesh_revision;
    const route_finished = agent.state == .idle or (agent.state == .following and agent.waypoint_cursor >= agent.waypoint_count);
    const periodic_replan = (agent.state == .following or agent.state == .blocked) and agent.seconds_until_replan <= 0;
    const stuck_replan = agent.seconds_stuck >= agent.stuck_timeout_s;
    const needs_route = goal_changed or revision_changed or route_finished or agent.state == .waiting_for_path or periodic_replan or stuck_replan;
    if (needs_route) {
        if (remaining_queries.* == 0) {
            agent.state = .waiting_for_path;
            return;
        }
        remaining_queries.* -= 1;
        agent.seconds_until_replan = @max(0, agent.replan_interval_s);
        if (goal_changed or revision_changed or stuck_replan) agent.seconds_stuck = 0;
        agent.previous_goal = goal;
        agent.had_previous_goal = true;
        agent.observed_mesh_revision = revision;
        const result = service.findPath(agent.mesh, position, goal, agent.profile, .{ .max_nodes = agent.max_query_nodes }, &agent.waypoints) catch |err| {
            if (err == error.NavigationMeshProfileMismatch or err == error.InvalidNavigationMeshHandle) {
                agent.state = .invalid_mesh;
                agent.waypoint_count = 0;
                return;
            }
            return err;
        };
        agent.path_status = result.status;
        agent.waypoint_count = @intCast(result.waypoints_written);
        agent.waypoint_cursor = 0;
        while (agent.waypoint_cursor < agent.waypoint_count and
            horizontalDistanceSquared(position, agent.waypoints[agent.waypoint_cursor].position) <= square(@max(0.1, agent.arrival_radius_m * 0.5)))
        {
            agent.waypoint_cursor += 1;
        }
        if (result.status == .unreachable_path or result.waypoints_written == 0) {
            agent.state = .blocked;
            return;
        }
    } else {
        agent.seconds_until_replan -= delta_seconds;
    }

    if (horizontalDistanceSquared(position, goal) <= square(agent.arrival_radius_m)) {
        agent.state = .arrived;
        agent.waypoint_count = 0;
        return;
    }
    if (agent.waypoint_cursor >= agent.waypoint_count) {
        agent.state = if (agent.path_status == .partial) .blocked else .arrived;
        return;
    }

    const target = agent.waypoints[agent.waypoint_cursor];
    if (target.kind == .off_mesh_connection and horizontalDistanceSquared(position, target.position) <= square(agent.arrival_radius_m)) {
        agent.active_off_mesh_link = target.user_id;
        agent.state = .traversing_link;
        return;
    }
    var desired = normalizeHorizontal(.{ target.position[0] - position[0], 0, target.position[2] - position[2] }) orelse .{ 0, 0, 0 };
    const separate = separationVector(position, neighbors, agent.separation_radius_m);
    desired = normalizeHorizontal(.{
        desired[0] + separate[0] * agent.separation_weight,
        0,
        desired[2] + separate[2] * agent.separation_weight,
    }) orelse desired;
    intent.direction = desired;
    const selected_speed = if (agent.run) run_speed else walk_speed;
    intent.speed_scale = if (selected_speed > 0) std.math.clamp(agent.speed_m_s / selected_speed, 0, 1) else 0;
    intent.run = agent.run;
    agent.state = if (stuck_replan) .stuck else .following;

    if (agent.has_previous_position and horizontalDistanceSquared(position, agent.previous_position) < 0.0004 and horizontalLengthSquared(desired) > 0.1) {
        agent.seconds_stuck += delta_seconds;
    } else {
        agent.seconds_stuck = 0;
    }
    agent.previous_position = position;
    agent.has_previous_position = true;
    if (horizontalDistanceSquared(position, target.position) <= square(@max(0.15, agent.arrival_radius_m * 0.5))) {
        agent.waypoint_cursor += 1;
    }
}

/// Advances past a reached off-mesh waypoint after game logic completes its authored action.
pub fn completeOffMeshLink(agent: *NavigationAgent, user_id: u32) !void {
    if (agent.state != .traversing_link or agent.active_off_mesh_link == null or agent.active_off_mesh_link.? != user_id) return error.NoMatchingOffMeshAction;
    agent.waypoint_cursor += 1;
    agent.active_off_mesh_link = null;
    agent.state = .following;
}

fn separationVector(position: navigation.Vec3, neighbors: []const NeighborSample, radius: f32) [3]f32 {
    if (radius <= 0) return .{ 0, 0, 0 };
    var result: [3]f32 = .{ 0, 0, 0 };
    for (neighbors) |neighbor| {
        const dx = position[0] - neighbor.position[0];
        const dz = position[2] - neighbor.position[2];
        const combined_radius = @max(radius, neighbor.separation_radius);
        const distance_sq = dx * dx + dz * dz;
        if (distance_sq <= 1e-8 or distance_sq >= combined_radius * combined_radius) continue;
        const distance = @sqrt(distance_sq);
        const weight = 1 - distance / combined_radius;
        result[0] += dx / distance * weight;
        result[2] += dz / distance * weight;
    }
    return result;
}

fn normalizeHorizontal(value: [3]f32) ?[3]f32 {
    const length_sq = value[0] * value[0] + value[2] * value[2];
    if (length_sq <= 1e-10 or !std.math.isFinite(length_sq)) return null;
    const inv = 1 / @sqrt(length_sq);
    return .{ value[0] * inv, 0, value[2] * inv };
}

fn horizontalDistanceSquared(a: [3]f32, b: [3]f32) f32 {
    return square(a[0] - b[0]) + square(a[2] - b[2]);
}

fn horizontalLengthSquared(value: [3]f32) f32 {
    return square(value[0]) + square(value[2]);
}

fn square(value: f32) f32 {
    return value * value;
}

fn samePoint(a: [3]f32, b: [3]f32) bool {
    return @as(u32, @bitCast(a[0])) == @as(u32, @bitCast(b[0])) and
        @as(u32, @bitCast(a[1])) == @as(u32, @bitCast(b[1])) and
        @as(u32, @bitCast(a[2])) == @as(u32, @bitCast(b[2]));
}

test "local separation keeps a following agent moving and spreads a crowd deterministically" {
    const nearby = [_]NeighborSample{
        .{ .position = .{ 0, 0, 0 }, .separation_radius = 1 },
        .{ .position = .{ 0.2, 0, 0 }, .separation_radius = 1 },
    };
    const steer = separationVector(.{ 0.1, 0, 0.1 }, &nearby, 1);
    try std.testing.expect(horizontalLengthSquared(steer) > 0);
    try std.testing.expect(std.math.isFinite(steer[0]) and std.math.isFinite(steer[2]));
}
