//! Headless procedural-world plugin contract for deterministic chunk generation and streaming.

const std = @import("std");
const engine = @import("engine");

/// Chunk width and height in generated sample cells.
pub const CHUNK_SIDE: usize = 8;
/// Number of generated sample cells in a chunk.
pub const CHUNK_CELL_COUNT: usize = CHUNK_SIDE * CHUNK_SIDE;
/// Maximum streaming radius accepted by this bounded example.
pub const MAX_STREAM_RADIUS: u8 = 4;
const MAX_TRACKED_CHUNKS: usize = (MAX_STREAM_RADIUS * 2 + 1) * (MAX_STREAM_RADIUS * 2 + 1);

const ChunkRecord = struct { entity: engine.EntityHandle, coord: ChunkCoord };

/// Integer coordinate of one world chunk.
pub const ChunkCoord = struct { x: i32, y: i32 };

/// One generated chunk stored as an ECS component.
pub const ProceduralChunk = struct {
    coord: ChunkCoord,
    seed: u64,
    heights: [CHUNK_CELL_COUNT]u8,
};

/// Streaming state shared by the procedural-world plugin.
pub const WorldStream = struct {
    center: ChunkCoord = .{ .x = 0, .y = 0 },
    radius: u8 = 1,
    seed: u64 = 0x5a454e4759,
    chunks_created: u64 = 0,
    chunks_removed: u64 = 0,
};

/// Registers chunk data and its streaming configuration resource.
pub const ProceduralWorldPlugin = struct {
    /// Stable plugin identity.
    pub const id = "examples.plugins.procedural_world";

    /// Installs the ECS chunk contract used by game-owned terrain adapters.
    pub fn build(app: *engine.App) !void {
        _ = try app.registerComponent(ProceduralChunk);
        try app.resources.insert(WorldStream, .{});
    }
};

/// Generates deterministic cell heights for `coord` from a stable little-endian seed key.
pub fn generateChunk(seed: u64, coord: ChunkCoord) ProceduralChunk {
    var chunk = ProceduralChunk{ .coord = coord, .seed = seed, .heights = undefined };
    for (0..CHUNK_CELL_COUNT) |index| {
        var key: [16]u8 = undefined;
        std.mem.writeInt(u64, key[0..8], seed, .little);
        std.mem.writeInt(i32, key[8..12], coord.x, .little);
        std.mem.writeInt(i32, key[12..16], coord.y, .little);
        var hasher = std.hash.Wyhash.init(seed);
        hasher.update(&key);
        var cell_key: [4]u8 = undefined;
        std.mem.writeInt(u32, &cell_key, @intCast(index), .little);
        hasher.update(&cell_key);
        chunk.heights[index] = @truncate(hasher.final() >> 24);
    }
    return chunk;
}

/// Keeps exactly the chunks within `WorldStream.radius` of `center` alive in the ECS world.
pub fn streamAround(app: *engine.App, center: ChunkCoord) !void {
    const stream = app.resources.get(WorldStream) orelse return error.WorldStreamMissing;
    const radius = @min(stream.radius, MAX_STREAM_RADIUS);
    stream.radius = radius;

    var existing: [MAX_TRACKED_CHUNKS]ChunkRecord = undefined;
    var existing_count: usize = 0;
    {
        var query = try app.world.query(.{ .read = .{ProceduralChunk} });
        defer query.deinit();
        while (query.next()) |row| {
            if (existing_count == existing.len) return error.StreamCapacityExceeded;
            existing[existing_count] = .{ .entity = row.entity, .coord = row.read(ProceduralChunk).coord };
            existing_count += 1;
        }
    }

    stream.center = center;
    const radius_i32: i32 = radius;
    var y = center.y - radius_i32;
    while (y <= center.y + radius_i32) : (y += 1) {
        var x = center.x - radius_i32;
        while (x <= center.x + radius_i32) : (x += 1) {
            const coord = ChunkCoord{ .x = x, .y = y };
            if (containsCoord(existing[0..existing_count], coord)) continue;
            try spawnChunk(app, generateChunk(stream.seed, coord));
            stream.chunks_created += 1;
        }
    }

    for (existing[0..existing_count]) |record| {
        if (isInRange(record.coord, center, radius)) continue;
        if (try app.world.despawn(record.entity)) stream.chunks_removed += 1;
    }
}

fn spawnChunk(app: *engine.App, chunk: ProceduralChunk) !void {
    const entity = try app.world.spawn();
    errdefer {
        _ = app.world.despawn(entity) catch false;
    }
    try app.world.set(entity, ProceduralChunk, chunk);
}

fn containsCoord(records: []const ChunkRecord, coord: ChunkCoord) bool {
    for (records) |record| if (sameCoord(record.coord, coord)) return true;
    return false;
}

fn sameCoord(a: ChunkCoord, b: ChunkCoord) bool {
    return a.x == b.x and a.y == b.y;
}

fn isInRange(coord: ChunkCoord, center: ChunkCoord, radius: u8) bool {
    const distance_x = @abs(@as(i64, coord.x) - center.x);
    const distance_y = @abs(@as(i64, coord.y) - center.y);
    return distance_x <= radius and distance_y <= radius;
}

fn countChunks(world: *engine.World) !usize {
    var query = try world.query(.{ .read = .{ProceduralChunk} });
    defer query.deinit();
    var count: usize = 0;
    while (query.next()) |_| count += 1;
    return count;
}

/// Generates, streams, then moves the active chunk window to demonstrate deterministic reuse.
pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    var app = engine.App.init(gpa.allocator(), .{});
    defer app.deinit();
    try app.addPlugin(ProceduralWorldPlugin);
    try app.initialize();
    try streamAround(&app, .{ .x = 0, .y = 0 });
    const before = try countChunks(&app.world);
    try streamAround(&app, .{ .x = 1, .y = 0 });
    const after = try countChunks(&app.world);
    std.debug.print("Procedural world streamed chunks: {d} active after generation, {d} after moving window.\n", .{ before, after });
}

test "procedural chunks are deterministic across runs and coordinates" {
    const a = generateChunk(1234, .{ .x = -7, .y = 12 });
    const b = generateChunk(1234, .{ .x = -7, .y = 12 });
    const other_seed = generateChunk(5678, .{ .x = -7, .y = 12 });
    try std.testing.expectEqual(a, b);
    try std.testing.expect(!std.mem.eql(u8, &a.heights, &other_seed.heights));
}

test "chunk streaming reuses overlap and despawns chunks outside the active window" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();
    try app.addPlugin(ProceduralWorldPlugin);
    try app.initialize();
    try streamAround(&app, .{ .x = 0, .y = 0 });
    try std.testing.expectEqual(@as(usize, 9), try countChunks(&app.world));
    const stream = app.resources.get(WorldStream).?;
    try std.testing.expectEqual(@as(u64, 9), stream.chunks_created);

    try streamAround(&app, .{ .x = 1, .y = 0 });
    try std.testing.expectEqual(@as(usize, 9), try countChunks(&app.world));
    try std.testing.expectEqual(@as(u64, 12), stream.chunks_created);
    try std.testing.expectEqual(@as(u64, 3), stream.chunks_removed);
}
