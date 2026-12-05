//! Backend-neutral character controller vtable, deterministic mock backend, and `CharacterService`.

const std = @import("std");
const engine = @import("engine");
const components = @import("components.zig");
const movement = @import("movement.zig");

const CharacterEvent = components.CharacterEvent;
const CharacterProfile = components.CharacterProfile;
const GroundState = components.GroundState;

/// Creation descriptor passed to `CharacterBackendVTable.create`.
pub const CharacterCreateDesc = struct {
    entity: engine.EntityHandle,
    profile: CharacterProfile,
    position: [3]f32 = .{ 0, 0, 0 },
};

/// Capsule shape descriptor passed to `CharacterBackendVTable.setShape`.
pub const CharacterShapeDesc = struct {
    radius: f32,
    half_height: f32,
};

/// Backend-neutral vtable implemented by physics backends (e.g. Jolt or `MockCharacterBackend`).
pub const CharacterBackendVTable = struct {
    create: *const fn (ctx: *anyopaque, desc: CharacterCreateDesc) anyerror!u64,
    destroy: *const fn (ctx: *anyopaque, handle: u64) void,
    update: *const fn (ctx: *anyopaque, handle: u64, dt: f32, gravity: [3]f32, step_height: f32) void,
    setPosition: *const fn (ctx: *anyopaque, handle: u64, pos: [3]f32) void,
    getPosition: *const fn (ctx: *anyopaque, handle: u64) [3]f32,
    setVelocity: *const fn (ctx: *anyopaque, handle: u64, vel: [3]f32) void,
    getVelocity: *const fn (ctx: *anyopaque, handle: u64) [3]f32,
    setShape: *const fn (ctx: *anyopaque, handle: u64, shape: CharacterShapeDesc) bool,
    getGroundState: *const fn (ctx: *anyopaque, handle: u64) GroundState,
    getGroundNormal: *const fn (ctx: *anyopaque, handle: u64) [3]f32,
    getGroundVelocity: *const fn (ctx: *anyopaque, handle: u64) [3]f32,
};

/// Deterministic headless character backend for unit tests and server/headless simulation.
pub const MockCharacterBackend = struct {
    /// Per-character simulated state stored by `MockCharacterBackend`.
    pub const Body = struct {
        entity: engine.EntityHandle,
        position: [3]f32,
        velocity: [3]f32 = .{ 0, 0, 0 },
        radius: f32,
        half_height: f32,
        max_slope_angle_rad: f32,
        ground_state: GroundState = .in_air,
        ground_normal: [3]f32 = .{ 0, 1, 0 },
        ground_velocity: [3]f32 = .{ 0, 0, 0 },
    };

    allocator: std.mem.Allocator,
    bodies: std.AutoHashMapUnmanaged(u64, Body) = .empty,
    next_handle: u64 = 1,

    /// World Y coordinate of the infinite floor plane.
    floor_height: f32 = 0.0,
    /// Optional ceiling Y coordinate used to test crouch/stand clearance.
    ceiling_height: ?f32 = null,
    /// Floor slope angle in radians (tilted along +X).
    slope_angle_rad: f32 = 0.0,
    /// Linear velocity of the supporting ground (e.g. moving platform).
    ground_velocity: [3]f32 = .{ 0, 0, 0 },
    /// Optional vertical wall plane at `x = wall_x` blocking +X movement.
    wall_x: ?f32 = null,

    /// Initializes a `MockCharacterBackend`.
    pub fn init(allocator: std.mem.Allocator) MockCharacterBackend {
        return .{ .allocator = allocator };
    }

    /// Releases all internal storage.
    pub fn deinit(self: *MockCharacterBackend) void {
        self.bodies.deinit(self.allocator);
    }

    /// Returns the number of active runtime character handles in the mock backend.
    pub fn activeCount(self: *const MockCharacterBackend) usize {
        return self.bodies.count();
    }

    /// Returns the `CharacterBackendVTable` bound to `MockCharacterBackend`.
    pub fn vtable() *const CharacterBackendVTable {
        return &VTABLE;
    }

    const VTABLE = CharacterBackendVTable{
        .create = createImpl,
        .destroy = destroyImpl,
        .update = updateImpl,
        .setPosition = setPositionImpl,
        .getPosition = getPositionImpl,
        .setVelocity = setVelocityImpl,
        .getVelocity = getVelocityImpl,
        .setShape = setShapeImpl,
        .getGroundState = getGroundStateImpl,
        .getGroundNormal = getGroundNormalImpl,
        .getGroundVelocity = getGroundVelocityImpl,
    };

    fn fromCtx(ctx: *anyopaque) *MockCharacterBackend {
        return @ptrCast(@alignCast(ctx));
    }

    fn createImpl(ctx: *anyopaque, desc: CharacterCreateDesc) anyerror!u64 {
        const self = fromCtx(ctx);
        const handle = self.next_handle;
        self.next_handle += 1;

        var body = Body{
            .entity = desc.entity,
            .position = movement.sanitizeVec3(desc.position),
            .radius = desc.profile.capsule_radius,
            .half_height = desc.profile.capsule_half_height,
            .max_slope_angle_rad = desc.profile.max_slope_angle_rad,
        };

        const min_center_y = self.floor_height + body.radius + body.half_height;
        if (body.position[1] <= min_center_y + 1e-3) {
            body.position[1] = min_center_y;
            body.ground_state = if (self.slope_angle_rad > body.max_slope_angle_rad) .on_steep_ground else .on_ground;
            body.ground_normal = .{ @sin(self.slope_angle_rad), @cos(self.slope_angle_rad), 0.0 };
            body.ground_velocity = self.ground_velocity;
        }

        try self.bodies.put(self.allocator, handle, body);
        return handle;
    }

    fn destroyImpl(ctx: *anyopaque, handle: u64) void {
        const self = fromCtx(ctx);
        _ = self.bodies.remove(handle);
    }

    fn updateImpl(ctx: *anyopaque, handle: u64, dt: f32, _: [3]f32, _: f32) void {
        const self = fromCtx(ctx);
        const body = self.bodies.getPtr(handle) orelse return;
        if (!std.math.isFinite(dt) or dt <= 0.0) return;

        body.position[0] += body.velocity[0] * dt;
        body.position[1] += body.velocity[1] * dt;
        body.position[2] += body.velocity[2] * dt;

        // Optional wall plane at x = wall_x blocking +X movement.
        if (self.wall_x) |wx| {
            const max_x = wx - body.radius;
            if (body.position[0] > max_x) {
                body.position[0] = max_x;
                if (body.velocity[0] > 0.0) body.velocity[0] = 0.0;
            }
        }

        // Optional ceiling plane.
        if (self.ceiling_height) |cy| {
            const max_center_y = cy - body.radius - body.half_height;
            if (body.position[1] > max_center_y) {
                body.position[1] = max_center_y;
                if (body.velocity[1] > 0.0) body.velocity[1] = 0.0;
            }
        }

        const min_center_y = self.floor_height + body.radius + body.half_height;
        if (body.position[1] <= min_center_y + 1e-4 and body.velocity[1] <= 0.0) {
            body.position[1] = min_center_y;
            body.velocity[1] = 0.0;
            body.ground_state = if (self.slope_angle_rad > body.max_slope_angle_rad) .on_steep_ground else .on_ground;
            body.ground_normal = .{ @sin(self.slope_angle_rad), @cos(self.slope_angle_rad), 0.0 };
            body.ground_velocity = self.ground_velocity;
        } else {
            body.ground_state = .in_air;
            body.ground_normal = .{ 0, 1, 0 };
            body.ground_velocity = .{ 0, 0, 0 };
        }
    }

    fn setPositionImpl(ctx: *anyopaque, handle: u64, pos: [3]f32) void {
        const self = fromCtx(ctx);
        const body = self.bodies.getPtr(handle) orelse return;
        body.position = movement.sanitizeVec3(pos);
    }

    fn getPositionImpl(ctx: *anyopaque, handle: u64) [3]f32 {
        const self = fromCtx(ctx);
        const body = self.bodies.getPtr(handle) orelse return .{ 0, 0, 0 };
        return body.position;
    }

    fn setVelocityImpl(ctx: *anyopaque, handle: u64, vel: [3]f32) void {
        const self = fromCtx(ctx);
        const body = self.bodies.getPtr(handle) orelse return;
        body.velocity = movement.sanitizeVec3(vel);
    }

    fn getVelocityImpl(ctx: *anyopaque, handle: u64) [3]f32 {
        const self = fromCtx(ctx);
        const body = self.bodies.getPtr(handle) orelse return .{ 0, 0, 0 };
        return body.velocity;
    }

    fn setShapeImpl(ctx: *anyopaque, handle: u64, shape: CharacterShapeDesc) bool {
        const self = fromCtx(ctx);
        const body = self.bodies.getPtr(handle) orelse return false;

        // Keep feet planted at current bottom Y.
        const feet_y = body.position[1] - body.radius - body.half_height;
        const new_top_y = feet_y + 2.0 * (shape.radius + shape.half_height);

        if (self.ceiling_height) |cy| {
            if (new_top_y > cy + 1e-4) {
                return false;
            }
        }

        body.radius = shape.radius;
        body.half_height = shape.half_height;
        body.position[1] = feet_y + shape.radius + shape.half_height;
        return true;
    }

    fn getGroundStateImpl(ctx: *anyopaque, handle: u64) GroundState {
        const self = fromCtx(ctx);
        const body = self.bodies.getPtr(handle) orelse return .in_air;
        return body.ground_state;
    }

    fn getGroundNormalImpl(ctx: *anyopaque, handle: u64) [3]f32 {
        const self = fromCtx(ctx);
        const body = self.bodies.getPtr(handle) orelse return .{ 0, 1, 0 };
        return body.ground_normal;
    }

    fn getGroundVelocityImpl(ctx: *anyopaque, handle: u64) [3]f32 {
        const self = fromCtx(ctx);
        const body = self.bodies.getPtr(handle) orelse return .{ 0, 0, 0 };
        return body.ground_velocity;
    }
};

/// Resource managing character controller runtime handles, active backend vtable, and emitted events.
pub const CharacterService = struct {
    allocator: std.mem.Allocator,
    backend_ctx: ?*anyopaque = null,
    backend_vtable: ?*const CharacterBackendVTable = null,
    entity_to_handle: std.AutoHashMapUnmanaged(u64, u64) = .empty,
    events: std.ArrayList(CharacterEvent) = .empty,

    /// Initializes a `CharacterService` without a backend attached.
    pub fn init(allocator: std.mem.Allocator) CharacterService {
        return .{ .allocator = allocator };
    }

    /// Destroys all live runtime handles on the attached backend and frees internal storage.
    pub fn deinit(self: *CharacterService) void {
        if (self.backend_ctx) |ctx| {
            if (self.backend_vtable) |vt| {
                var it = self.entity_to_handle.valueIterator();
                while (it.next()) |handle| {
                    vt.destroy(ctx, handle.*);
                }
            }
        }
        self.entity_to_handle.deinit(self.allocator);
        self.events.deinit(self.allocator);
    }

    /// Attaches a concrete backend implementation to this service.
    pub fn setBackend(self: *CharacterService, ctx: *anyopaque, vtable: *const CharacterBackendVTable) void {
        self.backend_ctx = ctx;
        self.backend_vtable = vtable;
    }

    /// Returns true if a backend vtable is currently attached.
    pub fn hasBackend(self: *const CharacterService) bool {
        return self.backend_ctx != null and self.backend_vtable != null;
    }

    /// Creates a runtime controller for `entity` and records its handle.
    pub fn createController(self: *CharacterService, desc: CharacterCreateDesc) !u64 {
        const ctx = self.backend_ctx orelse return error.MissingCharacterBackend;
        const vt = self.backend_vtable orelse return error.MissingCharacterBackend;

        const key: u64 = @bitCast(desc.entity);
        if (self.entity_to_handle.get(key)) |existing| {
            return existing;
        }

        const handle = try vt.create(ctx, desc);
        errdefer vt.destroy(ctx, handle);
        try self.entity_to_handle.put(self.allocator, key, handle);
        return handle;
    }

    /// Destroys the runtime controller associated with `entity`, if any.
    pub fn destroyController(self: *CharacterService, entity: engine.EntityHandle) void {
        const key: u64 = @bitCast(entity);
        const removed = self.entity_to_handle.fetchRemove(key) orelse return;
        if (self.backend_ctx) |ctx| {
            if (self.backend_vtable) |vt| {
                vt.destroy(ctx, removed.value);
            }
        }
    }

    /// Reaps any runtime handles whose entities are no longer alive in `world` or no longer
    /// have an active `CharacterController`.
    pub fn reapDespawned(self: *CharacterService, world: *const engine.World) void {
        var to_remove: [64]u64 = undefined;
        while (true) {
            var count: usize = 0;
            var it = self.entity_to_handle.iterator();
            while (it.next()) |entry| {
                const entity: engine.EntityHandle = @bitCast(entry.key_ptr.*);
                const alive = world.isAlive(entity);
                const active = if (alive)
                    if (world.getConst(entity, components.CharacterController)) |cc| cc.active else false
                else
                    false;

                if (!alive or !active) {
                    to_remove[count] = entry.key_ptr.*;
                    count += 1;
                    if (count == to_remove.len) break;
                }
            }
            if (count == 0) break;
            for (to_remove[0..count]) |key| {
                const entity: engine.EntityHandle = @bitCast(key);
                self.destroyController(entity);
            }
        }
    }

    /// Clears the per-tick event buffer while retaining allocated capacity.
    pub fn clearEvents(self: *CharacterService) void {
        self.events.clearRetainingCapacity();
    }

    /// Appends a `CharacterEvent` to the service's per-tick event buffer.
    pub fn pushEvent(self: *CharacterService, event: CharacterEvent) !void {
        try self.events.append(self.allocator, event);
    }

    /// Returns the number of active runtime controllers tracked by this service.
    pub fn activeControllerCount(self: *const CharacterService) usize {
        return self.entity_to_handle.count();
    }
};
