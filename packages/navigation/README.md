# Navigation provider

This optional package implements zengy.navigation with Recast/Detour and adds a fixed-update
agent system that writes character.MovementIntent. It uses [zrecast v0.1.1](https://github.com/pedronaugusto/zrecast),
which vendors RecastNavigation v1.6.0. The pinned source and Zig 0.17 compatibility changes are
recorded under third_party/zrecast. Review its licenses and upstream notices when redistributing.

## Coordinate and asset contract

Cooked geometry uses a right-handed coordinate system with Y up and all positions, extents,
agent dimensions, and speeds in meters. Pass selected static collision or GLB triangle geometry
as an indexed triangle soup; GLB parsing and collision filtering remain the asset pipeline's job.
Each mesh is cooked for one AgentProfile; cook separate assets for player, residents, and
animals when their clearance differs.

The bake.bake function produces the current ZENGYNAV versioned envelope, including backend identity,
agent profile, source/settings fingerprints, serialized Detour bytes, and a checksum. The loader
rejects unknown envelope versions, unsupported backend versions, mismatched profiles, truncated
data, and corrupt checksums. Fingerprints are deterministic over canonical little-endian source
geometry, bake settings, area authoring, and off-mesh link data.

## Use

    const engine = @import("engine");
    const zengy = @import("zengy");
    const character = @import("character");
    const navigation = zengy.navigation;
    const navigation_recast = @import("navigation_recast");

    const cooked = try navigation_recast.bake.bake(allocator, .{
        .vertices = &vertices,
        .indices = &indices,
    }, .{ .agent = .{ .radius_m = 0.3, .height_m = 1.7 } });
    defer allocator.free(cooked);

    var app = engine.App.init(allocator, .{});
    defer app.deinit();
    try app.registerModule(zengy.scene.graph.module());
    try app.registerModule(character.plugin.module());
    try app.registerModule(navigation_recast.module());
    try app.initialize();

    const service = app.resources.get(navigation.NavigationServiceResource).?.service;
    const mesh = try service.loadMesh(allocator, cooked);
    defer service.unloadMesh(mesh);

The navigation module declares engine.character.controller/1 as required, and the module graph
orders provider construction after character registration. For a development overlay, use
navigation_recast.debug with zengy.renderer.gizmos.GizmoService and reusable caller-owned DebugLineSegment
storage. The helper reports when that bounded buffer truncates the mesh view. The existing 3D
gizmo renderer can submit the queued lines in a visual application. Run this package from a source
checkout, or run the village target from the repository root:

    cd packages/navigation
    zig build test --summary all
    zig build run-village

    cd ../..
    zig build run-village

The integration test with the real CharacterVirtual controller is an external consumer fixture:

    cd tests/projects/navigation-jolt
    zig build test --summary all

## Agents, obstacles, and links

Add navigation_recast.NavigationAgent to a character entity and set its mesh, profile, game-owned
goal, speed, arrival radius, and separation tuning. The fixed-update system follows cached
waypoints and replans on destination changes, obstacle revision changes, route exhaustion, a
timer, or detected lack of movement. A per-tick query budget prevents a crowd from issuing an
unbounded burst of path requests. Nearby agents receive deterministic horizontal separation. The
navigation system writes MovementIntent only; the character controller and physics decide actual
collision and movement, and navigation never moves or teleports an entity.

Dynamic cylinder and box obstacles are applied as a query-time overlay and increment the mesh
revision. The provider rejects routes through them and tries projected walkable detours whose
segments stay on the navmesh. The game must update the obstacle overlay along with its physics
collider; the overlay does not create or remove physics bodies. Removing an obstacle invalidates
cached paths so agents can replan. This single-region provider does not rebake or stream world
tiles; Phase 7 can add region lifecycle and tile-cache integration.

Author off_mesh_connections with a game-owned user_id. When an agent reaches one, its state
becomes traversing_link, active_off_mesh_link exposes the action id, and the intent is stopped.
The game performs the jump, door interaction, ladder climb, or other traversal and calls
agents.completeOffMeshLink after the action; the game retains control of the action itself.

## Debugging and limits

NavigationAgent.state, path_status, waypoints, active_off_mesh_link, and the service's
mesh revision provide headless debug state for logs. navigation_recast.debug can extract bounded
mesh edges and queue mesh, path, and agent overlays through the existing gizmo contract. Detour
bounds node visits to 4..65,535 per query, the service validates finite coordinates, and the agent
path cache stores at most 48 corners. Larger routes are returned as partial and followed with a
later replan.

## License

The provider is distributed under the repository license. Its zrecast dependency and vendored
RecastNavigation sources retain their upstream licenses; preserve those notices in redistributions.
