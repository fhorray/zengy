//! Backend-neutral character controller vtable, deterministic mock backend, and `CharacterService`.

const std = @import("std");
const engine = @import("engine");
const components = @import("components.zig");
const movement = @import("movement.zig");

const CharacterEvent = components.CharacterEvent;
const CharacterProfile = components.CharacterProfile;
const CharacterStance = components.CharacterStance;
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
    /// Optional previous capsule half-height used to keep feet planted during stance transitions.
    prev_half_height: ?f32 = null,
};

/// Backend-neutral vtable implemented by physics backends (e.g. Jolt or `MockCharacterBackend`).
pub const CharacterBackendVTable = struct {
    create: *const fn (ctx: *anyopaque, desc: CharacterCreateDesc) anyerror!u64,
    destroy: *const fn (ctx: *anyopaque, handle: u64) void,
    update: *const fn (ctx: *anyopaque, handle: u64, dt: f32, gravity: [3]f32, step_height: f32) anyerror!void,
    setPosition: *const fn (ctx: *anyopaque, handle: u64, pos: [3]f32) void,
    getPosition: *const fn (ctx: *anyopaque, handle: u64) [3]f32,
    setVelocity: *const fn (ctx: *anyopaque, handle: u64, vel: [3]f32) void,
    getVelocity: *const fn (ctx: *anyopaque, handle: u64) [3]f32,
    setShape: *const fn (ctx: *anyopaque, handle: u64, shape: CharacterShapeDesc) bool,
    getGroundState: *const fn (ctx: *anyopaque, handle: u64) GroundState,
    getGroundNormal: *const fn (ctx: *anyopaque, handle: u64) [3]f32,
    getGroundVelocity: *const fn (ctx: *anyopaque, handle: u64) [3]f32,
};

/// Per-entity previous/current world-space pose history for fixed-timestep visual interpolation.
pub const PoseHistory = struct {
    prev_pos: [3]f32 = .{ 0, 0, 0 },
    prev_rot: [4]f32 = .{ 0, 0, 0, 1 },
    curr_pos: [3]f32 = .{ 0, 0, 0 },
    curr_rot: [4]f32 = .{ 0, 0, 0, 1 },
    initialized: bool = false,
};

/// Snapshot of backend-owned `CharacterProfile` fields used to detect when a controller
/// must be rebuilt on the backend.
pub const ProfileSnapshot = struct {
    capsule_radius: f32,
    capsule_half_height: f32,
    max_slope_angle_rad: f32,
    push_strength: f32,
    collision_layer: u32,
    collision_mask: u32,

    /// Captures backend-owned configuration fields from `p`.
    pub fn fromProfile(p: CharacterProfile) ProfileSnapshot {
        return .{
            .capsule_radius = p.capsule_radius,
            .capsule_half_height = p.capsule_half_height,
            .max_slope_angle_rad = p.max_slope_angle_rad,
            .push_strength = p.push_strength,
            .collision_layer = p.collision_layer,
            .collision_mask = p.collision_mask,
        };
    }

    /// Returns `true` when both snapshots have identical backend configuration fields.
    pub fn eql(a: ProfileSnapshot, b: ProfileSnapshot) bool {
        return a.capsule_radius == b.capsule_radius and
            a.capsule_half_height == b.capsule_half_height and
            a.max_slope_angle_rad == b.max_slope_angle_rad and
            a.push_strength == b.push_strength and
            a.collision_layer == b.collision_layer and
            a.collision_mask == b.collision_mask;
    }

    /// Computes a 64-bit Wyhash digest over all snapshot fields.
    pub fn hash(self: ProfileSnapshot) u64 {
        var h = std.hash.Wyhash.init(0);
        h.update(std.mem.asBytes(&self.capsule_radius));
        h.update(std.mem.asBytes(&self.capsule_half_height));
        h.update(std.mem.asBytes(&self.max_slope_angle_rad));
        h.update(std.mem.asBytes(&self.push_strength));
        h.update(std.mem.asBytes(&self.collision_layer));
        h.update(std.mem.asBytes(&self.collision_mask));
        return h.final();
    }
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
        collision_layer: u32 = 1,
        collision_mask: u32 = 0xFFFF_FFFF,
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
    /// When true, `create()` returns `error.BackendFailed` to test creation/rebuild rollback.
    fail_creates: bool = false,
    /// When true, `update()` returns `error.BackendFailed` to test error propagation.
    fail_updates: bool = false,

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
        if (self.fail_creates) return error.BackendFailed;
        const handle = self.next_handle;
        self.next_handle += 1;

        var body = Body{
            .entity = desc.entity,
            .position = movement.sanitizeVec3(desc.position),
            .radius = desc.profile.capsule_radius,
            .half_height = desc.profile.capsule_half_height,
            .max_slope_angle_rad = desc.profile.max_slope_angle_rad,
            .collision_layer = desc.profile.collision_layer,
            .collision_mask = desc.profile.collision_mask,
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

    fn updateImpl(ctx: *anyopaque, handle: u64, dt: f32, _: [3]f32, _: f32) anyerror!void {
        const self = fromCtx(ctx);
        if (self.fail_updates) return error.BackendFailed;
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
    pose_history: std.AutoHashMapUnmanaged(u64, PoseHistory) = .empty,
    profile_snapshots: std.AutoHashMapUnmanaged(u64, ProfileSnapshot) = .empty,
    applied_profiles: std.AutoHashMapUnmanaged(u64, CharacterProfile) = .empty,
    failed_profile_hashes: std.AutoHashMapUnmanaged(u64, u64) = .empty,
    events: std.ArrayList(CharacterEvent) = .empty,

    /// Initializes a `CharacterService` without a backend attached.
    pub fn init(allocator: std.mem.Allocator) CharacterService {
        return .{ .allocator = allocator };
    }

    /// Destroys all live runtime handles on the attached backend and frees internal storage.
    pub fn deinit(self: *CharacterService) void {
        self.clearBackend();
        self.entity_to_handle.deinit(self.allocator);
        self.pose_history.deinit(self.allocator);
        self.profile_snapshots.deinit(self.allocator);
        self.applied_profiles.deinit(self.allocator);
        self.failed_profile_hashes.deinit(self.allocator);
        self.events.deinit(self.allocator);
    }

    /// Destroys all active controllers on the current backend, clears handle/pose/snapshot maps,
    /// and detaches the backend.
    pub fn clearBackend(self: *CharacterService) void {
        if (self.backend_ctx) |ctx| {
            if (self.backend_vtable) |vt| {
                var it = self.entity_to_handle.valueIterator();
                while (it.next()) |handle| {
                    vt.destroy(ctx, handle.*);
                }
            }
        }
        // Release map storage as well as entries. This makes repeated shutdown calls safe
        // and prevents retaining allocations after detaching a backend.
        self.entity_to_handle.deinit(self.allocator);
        self.entity_to_handle = .empty;
        self.pose_history.deinit(self.allocator);
        self.pose_history = .empty;
        self.profile_snapshots.deinit(self.allocator);
        self.profile_snapshots = .empty;
        self.applied_profiles.deinit(self.allocator);
        self.applied_profiles = .empty;
        self.failed_profile_hashes.deinit(self.allocator);
        self.failed_profile_hashes = .empty;
        self.backend_ctx = null;
        self.backend_vtable = null;
    }

    /// Safely replaces the active backend: destroys any active controllers on the previous
    /// backend and clears handle/interpolation state before binding the new backend.
    pub fn setBackend(self: *CharacterService, ctx: *anyopaque, vtable: *const CharacterBackendVTable) void {
        self.clearBackend();
        self.backend_ctx = ctx;
        self.backend_vtable = vtable;
    }

    /// Returns true if a backend vtable is currently attached.
    pub fn hasBackend(self: *const CharacterService) bool {
        return self.backend_ctx != null and self.backend_vtable != null;
    }

    /// Returns true if `entity` has a live runtime handle registered in this service.
    pub fn hasController(self: *const CharacterService, entity: engine.EntityHandle) bool {
        return self.entity_to_handle.contains(@bitCast(entity));
    }

    /// Returns the runtime handle for `entity`, or `null` if none is registered.
    pub fn getHandle(self: *const CharacterService, entity: engine.EntityHandle) ?u64 {
        return self.entity_to_handle.get(@bitCast(entity));
    }

    /// Creates a runtime controller for `entity` and records its handle and profile snapshot.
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
        errdefer _ = self.entity_to_handle.remove(key);
        try self.profile_snapshots.put(self.allocator, key, ProfileSnapshot.fromProfile(desc.profile));
        errdefer _ = self.profile_snapshots.remove(key);
        try self.applied_profiles.put(self.allocator, key, desc.profile);
        _ = self.failed_profile_hashes.remove(key);
        return handle;
    }

    /// Transactionally rebuilds the backend controller for `entity` with `profile` and `stance`.
    /// Creates the new backend handle before destroying the old one, preserving pose, velocity,
    /// stance, and `PoseHistory`. If creation or stance restoration fails, the previous controller
    /// remains intact and registered, and `applied_profile` is preserved.
    pub fn rebuildController(
        self: *CharacterService,
        entity: engine.EntityHandle,
        profile: CharacterProfile,
        stance: CharacterStance,
    ) !u64 {
        const ctx = self.backend_ctx orelse return error.MissingCharacterBackend;
        const vt = self.backend_vtable orelse return error.MissingCharacterBackend;

        const key: u64 = @bitCast(entity);
        const handle_ptr = self.entity_to_handle.getPtr(key) orelse return error.ControllerNotFound;
        const snap_ptr = self.profile_snapshots.getPtr(key) orelse return error.ControllerNotFound;
        const old_handle = handle_ptr.*;

        const cur_pos = vt.getPosition(ctx, old_handle);
        const cur_vel = vt.getVelocity(ctx, old_handle);
        const req_snap = ProfileSnapshot.fromProfile(profile);

        const new_handle = vt.create(ctx, .{
            .entity = entity,
            .profile = profile,
            .position = cur_pos,
        }) catch |err| {
            self.failed_profile_hashes.put(self.allocator, key, req_snap.hash()) catch {};
            return err;
        };
        errdefer vt.destroy(ctx, new_handle);

        if (stance == .crouching) {
            const accepted = vt.setShape(ctx, new_handle, .{
                .radius = profile.capsule_radius,
                .half_height = profile.crouch_half_height,
                .prev_half_height = profile.capsule_half_height,
            });
            if (!accepted) {
                self.failed_profile_hashes.put(self.allocator, key, req_snap.hash()) catch {};
                return error.StanceRestoreFailed;
            }
            vt.setPosition(ctx, new_handle, cur_pos);
        }

        vt.setVelocity(ctx, new_handle, cur_vel);

        try self.applied_profiles.ensureUnusedCapacity(self.allocator, 1);

        handle_ptr.* = new_handle;
        snap_ptr.* = req_snap;
        self.applied_profiles.putAssumeCapacity(key, profile);
        _ = self.failed_profile_hashes.remove(key);
        vt.destroy(ctx, old_handle);
        return new_handle;
    }

    /// Destroys the runtime controller associated with `entity`, if any.
    pub fn destroyController(self: *CharacterService, entity: engine.EntityHandle) void {
        const key: u64 = @bitCast(entity);
        _ = self.pose_history.remove(key);
        _ = self.profile_snapshots.remove(key);
        _ = self.applied_profiles.remove(key);
        _ = self.failed_profile_hashes.remove(key);
        const removed = self.entity_to_handle.fetchRemove(key) orelse return;
        if (self.backend_ctx) |ctx| {
            if (self.backend_vtable) |vt| {
                vt.destroy(ctx, removed.value);
            }
        }
    }

    /// Returns true if backend-owned fields of `profile` differ from the recorded snapshot for `entity`
    /// and this exact profile configuration has not already failed a rebuild.
    pub fn needsProfileRebuild(self: *const CharacterService, entity: engine.EntityHandle, profile: CharacterProfile) bool {
        const key: u64 = @bitCast(entity);
        const snap = self.profile_snapshots.get(key) orelse return false;
        const req_snap = ProfileSnapshot.fromProfile(profile);
        if (snap.eql(req_snap)) return false;
        if (self.failed_profile_hashes.get(key)) |failed_hash| {
            if (failed_hash == req_snap.hash()) return false;
        }
        return true;
    }

    /// Synchronizes non-backend profile fields (e.g. `max_walk_speed`) into `applied_profiles`
    /// when the requested backend snapshot matches the active backend snapshot, clearing any
    /// prior rebuild-failure marker.
    pub fn syncProfileState(self: *CharacterService, entity: engine.EntityHandle, profile: CharacterProfile) void {
        const key: u64 = @bitCast(entity);
        const snap = self.profile_snapshots.get(key) orelse return;
        const req_snap = ProfileSnapshot.fromProfile(profile);
        if (snap.eql(req_snap)) {
            _ = self.failed_profile_hashes.remove(key);
            self.applied_profiles.put(self.allocator, key, profile) catch {};
        }
    }

    /// Returns the currently applied `CharacterProfile` active on the backend for `entity`.
    pub fn getAppliedProfile(self: *const CharacterService, entity: engine.EntityHandle) ?CharacterProfile {
        return self.applied_profiles.get(@bitCast(entity));
    }

    /// Returns true if the most recent profile rebuild for `entity` failed.
    pub fn hasProfileRebuildFailed(self: *const CharacterService, entity: engine.EntityHandle) bool {
        return self.failed_profile_hashes.contains(@bitCast(entity));
    }

    /// Records the latest simulated world-space pose for `entity`.
    /// When `reset_history` is true (e.g. on spawn or teleport), sets `prev = curr`.
    pub fn recordPose(self: *CharacterService, entity: engine.EntityHandle, pos: [3]f32, rot: [4]f32, reset_history: bool) !void {
        const key: u64 = @bitCast(entity);
        if (self.pose_history.getPtr(key)) |hist| {
            if (reset_history or !hist.initialized) {
                hist.prev_pos = pos;
                hist.prev_rot = rot;
            } else {
                hist.prev_pos = hist.curr_pos;
                hist.prev_rot = hist.curr_rot;
            }
            hist.curr_pos = pos;
            hist.curr_rot = rot;
            hist.initialized = true;
        } else {
            try self.pose_history.put(self.allocator, key, .{
                .prev_pos = pos,
                .prev_rot = rot,
                .curr_pos = pos,
                .curr_rot = rot,
                .initialized = true,
            });
        }
    }

    /// Returns the recorded `PoseHistory` for `entity`, if any.
    pub fn getPoseHistory(self: *const CharacterService, entity: engine.EntityHandle) ?PoseHistory {
        return self.pose_history.get(@bitCast(entity));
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
