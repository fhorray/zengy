//! Offline Recast cooking for selected static, meter-scaled triangle geometry.

const std = @import("std");
const navigation = @import("zengy").navigation;
const zrecast = @import("zrecast");

/// Geometry consumed by the offline cooker, in right-handed Y-up meters.
pub const TriangleSoup = struct {
    /// Interleaved XYZ positions; length must be a non-zero multiple of three.
    vertices: []const f32,
    /// Triangle indices into `vertices`; length must be a non-zero multiple of three.
    indices: []const i32,
};

/// Recast parameters for one agent class and one cooked navigation region.
pub const BakeSettings = struct {
    /// Radius, height, climb and slope limits for this cooked mesh.
    agent: navigation.AgentProfile = .{},
    /// Horizontal voxel size in meters.
    cell_size_m: f32 = 0.2,
    /// Vertical voxel size in meters.
    cell_height_m: f32 = 0.1,
    /// Minimum compact regions before pruning, in Recast's squared-cell units.
    region_min_size: f32 = 8,
    /// Minimum merge region size, in Recast's squared-cell units.
    region_merge_size: f32 = 20,
    /// Maximum simplified contour edge length in meters.
    edge_max_length_m: f32 = 12,
    /// Maximum contour deviation in meters.
    edge_max_error_m: f32 = 1.3,
    /// Maximum vertices per output polygon.
    vertices_per_polygon: i32 = 6,
    /// Detail sample distance multiplier; zero disables detail sampling.
    detail_sample_distance: f32 = 6,
    /// Maximum detail sample deviation in meters.
    detail_sample_max_error_m: f32 = 1,

    /// Rejects values that would create invalid or unbounded bake configuration.
    pub fn validate(self: BakeSettings) !void {
        try self.agent.validate();
        if (!positive(self.cell_size_m) or !positive(self.cell_height_m) or
            !nonNegative(self.region_min_size) or !nonNegative(self.region_merge_size) or
            !positive(self.edge_max_length_m) or !positive(self.edge_max_error_m) or
            self.vertices_per_polygon < 3 or self.vertices_per_polygon > 6 or
            !nonNegative(self.detail_sample_distance) or !nonNegative(self.detail_sample_max_error_m))
        {
            return error.InvalidNavigationBakeSettings;
        }
    }
};

/// Recast area labels and game-owned off-mesh routes for one region.
///
/// Off-mesh connections pause the character agent at their authored user ID. The game performs
/// the jump, door interaction, ladder climb, or teleport and then calls completeOffMeshLink.
pub const BakeAuthoring = struct {
    /// Walkable area volumes applied after slope classification.
    areas: []const zrecast.AreaVolume = &.{},
    /// Flags assigned to each area index; null gives Recast's walkable defaults.
    area_flags: ?*[64]u16 = null,
    /// Explicit links between disconnected walkable surfaces.
    off_mesh_connections: []const zrecast.OffMeshConnection = &.{},
};

/// Bakes geometry into a versioned, checksummed asset accepted by the navigation service.
///
/// One asset is cooked for one `AgentProfile`; use separate assets for residents, animals,
/// or any other class with different clearance. The caller's allocator owns the returned bytes.
pub fn bake(allocator: std.mem.Allocator, soup: TriangleSoup, settings: BakeSettings) ![]u8 {
    return bakeWithAuthoring(allocator, soup, settings, .{});
}

/// Bakes selected static triangle geometry with areas and optional game-action links.
pub fn bakeWithAuthoring(allocator: std.mem.Allocator, soup: TriangleSoup, settings: BakeSettings, authoring: BakeAuthoring) ![]u8 {
    try settings.validate();
    try validateSoup(soup);
    try validateAuthoring(authoring);

    var config = zrecast.defaultConfig();
    config.cell_size = settings.cell_size_m;
    config.cell_height = settings.cell_height_m;
    config.agent_height = settings.agent.height_m;
    config.agent_radius = settings.agent.radius_m;
    config.agent_max_climb = settings.agent.max_climb_m;
    config.agent_max_slope = settings.agent.max_slope_degrees;
    config.region_min_size = settings.region_min_size;
    config.region_merge_size = settings.region_merge_size;
    config.edge_max_len = settings.edge_max_length_m;
    config.edge_max_error = settings.edge_max_error_m;
    config.verts_per_poly = settings.vertices_per_polygon;
    config.detail_sample_dist = settings.detail_sample_distance;
    config.detail_sample_max_error = settings.detail_sample_max_error_m;
    config.tile_size = 0;

    var bake_log: [2048]u8 = undefined;
    const authored_areas: ?zrecast.AreaAuthoring = if (authoring.areas.len != 0 or authoring.area_flags != null)
        .{ .volumes = authoring.areas, .area_flags = authoring.area_flags }
    else
        null;
    const poly_mesh = try zrecast.PolyMesh.bake(config, .{
        .verts = soup.vertices,
        .tris = soup.indices,
    }, authored_areas, &bake_log);
    defer poly_mesh.deinit();

    const tile_authoring: ?zrecast.TileAuthoring = if (authoring.off_mesh_connections.len != 0)
        .{ .connections = authoring.off_mesh_connections }
    else
        null;
    const mesh = try zrecast.NavMesh.initFromPolyMesh(poly_mesh, tile_authoring);
    defer mesh.deinit();
    const image = try mesh.serialize();
    defer image.deinit();

    const source_fingerprint = try fingerprintSoup(allocator, soup);
    const settings_fingerprint = try fingerprintSettings(allocator, settings, authoring);
    return navigation.encodeCookedMesh(allocator, .{
        .backend_id = backend_id,
        .backend_version = backend_version,
        .agent_profile = settings.agent,
        .source_fingerprint = source_fingerprint,
        .settings_fingerprint = settings_fingerprint,
        .payload = image.bytes,
    });
}

/// Stable identity for this Recast/Detour serialization provider.
pub const backend_id: navigation.BackendId = 0x7f43_6c9a_4128_4d35_a8c1_d690_27b5_1101;
/// Cooked payload revision accepted by this provider.
pub const backend_version: u32 = 1;

fn positive(value: f32) bool {
    return std.math.isFinite(value) and value > 0;
}

fn nonNegative(value: f32) bool {
    return std.math.isFinite(value) and value >= 0;
}

fn validateSoup(soup: TriangleSoup) !void {
    if (soup.vertices.len == 0 or soup.vertices.len % 3 != 0 or soup.indices.len == 0 or soup.indices.len % 3 != 0) return error.InvalidTriangleSoup;
    if (soup.vertices.len / 3 > 4_000_000 or soup.indices.len / 3 > 4_000_000) return error.NavigationGeometryLimitExceeded;
    const vertex_count = soup.vertices.len / 3;
    for (soup.vertices) |coordinate| if (!std.math.isFinite(coordinate)) return error.InvalidTriangleSoup;
    for (soup.indices) |index| {
        if (index < 0 or @as(usize, @intCast(index)) >= vertex_count) return error.InvalidTriangleSoup;
    }
}

fn validateAuthoring(authoring: BakeAuthoring) !void {
    for (authoring.areas) |area| {
        if (!std.math.isFinite(area.y_min) or !std.math.isFinite(area.y_max) or area.y_min > area.y_max) return error.InvalidNavigationBakeAuthoring;
        for (area.xz_min) |v| if (!std.math.isFinite(v)) return error.InvalidNavigationBakeAuthoring;
        for (area.xz_max) |v| if (!std.math.isFinite(v)) return error.InvalidNavigationBakeAuthoring;
        if (!std.math.isFinite(area.radius) or area.radius < 0) return error.InvalidNavigationBakeAuthoring;
        if (area.vert_count < 0 or (area.vert_count > 0 and area.verts == null)) return error.InvalidNavigationBakeAuthoring;
        if (area.verts) |vertices| {
            for (vertices[0 .. @as(usize, @intCast(area.vert_count)) * 3]) |v| if (!std.math.isFinite(v)) return error.InvalidNavigationBakeAuthoring;
        }
    }
    for (authoring.off_mesh_connections) |connection| {
        for (connection.start) |v| if (!std.math.isFinite(v)) return error.InvalidNavigationBakeAuthoring;
        for (connection.end) |v| if (!std.math.isFinite(v)) return error.InvalidNavigationBakeAuthoring;
        if (!std.math.isFinite(connection.radius) or connection.radius <= 0) return error.InvalidNavigationBakeAuthoring;
    }
    if (authoring.area_flags) |flags| if (flags[0] != 0) return error.InvalidNavigationBakeAuthoring;
}

fn appendInt(allocator: std.mem.Allocator, bytes: *std.ArrayList(u8), value: anytype) !void {
    const T = @TypeOf(value);
    var encoded: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &encoded, value, .little);
    try bytes.appendSlice(allocator, &encoded);
}

fn fingerprintSoup(allocator: std.mem.Allocator, soup: TriangleSoup) !u128 {
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(allocator);
    try appendInt(allocator, &bytes, @as(u64, @intCast(soup.vertices.len)));
    try appendInt(allocator, &bytes, @as(u64, @intCast(soup.indices.len)));
    for (soup.vertices) |value| try appendInt(allocator, &bytes, @as(u32, @bitCast(value)));
    for (soup.indices) |value| try appendInt(allocator, &bytes, @as(u32, @bitCast(value)));
    return navigation.fingerprint(bytes.items);
}

fn fingerprintSettings(allocator: std.mem.Allocator, settings: BakeSettings, authoring: BakeAuthoring) !u128 {
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(allocator);
    inline for (.{
        settings.agent.radius_m,
        settings.agent.height_m,
        settings.agent.max_climb_m,
        settings.agent.max_slope_degrees,
        settings.cell_size_m,
        settings.cell_height_m,
        settings.region_min_size,
        settings.region_merge_size,
        settings.edge_max_length_m,
        settings.edge_max_error_m,
    }) |value| try appendInt(allocator, &bytes, @as(u32, @bitCast(value)));
    try appendInt(allocator, &bytes, settings.vertices_per_polygon);
    try appendInt(allocator, &bytes, @as(u32, @bitCast(settings.detail_sample_distance)));
    try appendInt(allocator, &bytes, @as(u32, @bitCast(settings.detail_sample_max_error_m)));
    try appendInt(allocator, &bytes, @as(u64, @intCast(authoring.areas.len)));
    for (authoring.areas) |area| {
        try appendInt(allocator, &bytes, @backingInt(area.shape));
        try appendInt(allocator, &bytes, area.area);
        try appendInt(allocator, &bytes, @as(u32, @bitCast(area.y_min)));
        try appendInt(allocator, &bytes, @as(u32, @bitCast(area.y_max)));
        try appendInt(allocator, &bytes, area.vert_count);
        for (area.xz_min) |value| try appendInt(allocator, &bytes, @as(u32, @bitCast(value)));
        for (area.xz_max) |value| try appendInt(allocator, &bytes, @as(u32, @bitCast(value)));
        try appendInt(allocator, &bytes, @as(u32, @bitCast(area.radius)));
        if (area.verts) |vertices| {
            for (vertices[0 .. @as(usize, @intCast(area.vert_count)) * 3]) |value| try appendInt(allocator, &bytes, @as(u32, @bitCast(value)));
        }
    }
    if (authoring.area_flags) |flags| {
        try appendInt(allocator, &bytes, @as(u8, 1));
        for (flags) |value| try appendInt(allocator, &bytes, value);
    } else {
        try appendInt(allocator, &bytes, @as(u8, 0));
    }
    try appendInt(allocator, &bytes, @as(u64, @intCast(authoring.off_mesh_connections.len)));
    for (authoring.off_mesh_connections) |connection| {
        for (connection.start) |value| try appendInt(allocator, &bytes, @as(u32, @bitCast(value)));
        for (connection.end) |value| try appendInt(allocator, &bytes, @as(u32, @bitCast(value)));
        try appendInt(allocator, &bytes, @as(u32, @bitCast(connection.radius)));
        try appendInt(allocator, &bytes, connection.area);
        try appendInt(allocator, &bytes, connection.flags);
        try appendInt(allocator, &bytes, connection.bidirectional);
        try appendInt(allocator, &bytes, connection.user_id);
    }
    return navigation.fingerprint(bytes.items);
}

test "bake settings reject invalid dimensions and bounds" {
    try std.testing.expectError(error.InvalidNavigationBakeSettings, (BakeSettings{ .cell_size_m = 0 }).validate());
    try std.testing.expectError(error.InvalidNavigationBakeSettings, (BakeSettings{ .vertices_per_polygon = 7 }).validate());
}

test "triangle soup rejects malformed indices and non-finite coordinates" {
    try std.testing.expectError(error.InvalidTriangleSoup, validateSoup(.{ .vertices = &.{ 0, 0, 0 }, .indices = &.{ 0, 1, 2 } }));
    try std.testing.expectError(error.InvalidTriangleSoup, validateSoup(.{ .vertices = &.{ 0, 0, std.math.inf(f32) }, .indices = &.{ 0, 0, 0 } }));
}
