//! Host-facing `PhysicsService` (`engine.physics/1`) managing backend ownership,
//! authoritative ECS-to-backend handle mapping, capability-checked queries, and
//! deterministic simulation stepping.

const std = @import("std");
const engine = @import("engine");
const capabilities = @import("../capabilities.zig");
const components = @import("../components.zig");
const config_mod = @import("../config.zig");
const events = @import("../collision/events.zig");
const queries = @import("../queries/queries.zig");
const interface = @import("../backend/interface.zig");
const cabi = @import("../backend/cabi.zig");

/// Default owner ID used when callers invoke `setBackend` without an explicit module owner.
pub const DEFAULT_OWNER_ID: u64 = 1;

/// Host-facing physics service (`engine.physics/1`).
///
/// Maintains authoritative `EntityHandle <-> body_id` and `EntityHandle -> collider_id`
/// mappings so `physics.sync_out` sees newly created bodies on the exact same tick without
/// waiting for deferred ECS command flush.
pub const PhysicsService = struct {
    allocator: std.mem.Allocator,
    config: config_mod.PhysicsConfig = .{},
    backend: ?interface.BackendInstance = null,
    /// C-ABI attachment point for dynamically loaded plugins. Takes precedence when populated.
    slot: cabi.Slot = .{},
    step_count: u64 = 0,
    active_step_count: u64 = 0,
    last_dt: f32 = 0,
    /// Authoritative body id -> owning entity map.
    live_bodies: std.AutoHashMapUnmanaged(u64, engine.EntityHandle) = .empty,
    /// Authoritative entity -> body id map (visible immediately within the same stage).
    entity_to_body: std.AutoHashMapUnmanaged(engine.EntityHandle, u64) = .empty,
    /// Authoritative entity -> separate collider id map.
    entity_to_collider: std.AutoHashMapUnmanaged(engine.EntityHandle, u64) = .empty,
    /// Entities whose `createBody` failed in the current epoch so we do not retry every tick.
    failed_entities: std.AutoHashMapUnmanaged(engine.EntityHandle, u32) = .empty,
    /// Bumped whenever the backend changes; invalidates handles from the previous backend.
    backend_epoch: u32 = 0,
    skipped_static_count: usize = 0,
    skipped_unchanged_dynamic: usize = 0,

    pub fn init(allocator: std.mem.Allocator) PhysicsService {
        return .{ .allocator = allocator };
    }

    pub fn initWithConfig(allocator: std.mem.Allocator, config: config_mod.PhysicsConfig) PhysicsService {
        return .{
            .allocator = allocator,
            .config = config,
        };
    }

    pub fn initWithBackend(
        allocator: std.mem.Allocator,
        vtable: *const interface.PhysicsBackendVTable,
        backend_ctx: *anyopaque,
    ) PhysicsService {
        var svc = PhysicsService.init(allocator);
        svc.backend = .{
            .owner_id = DEFAULT_OWNER_ID,
            .vtable = vtable,
            .context = backend_ctx,
        };
        svc.slot.owner_id = DEFAULT_OWNER_ID;
        return svc;
    }

    /// Releases bookkeeping and destroys all bodies/colliders still alive on the backend.
    pub fn deinit(self: *PhysicsService) void {
        self.deinitBodies();
        self.live_bodies.deinit(self.allocator);
        self.entity_to_body.deinit(self.allocator);
        self.entity_to_collider.deinit(self.allocator);
        self.failed_entities.deinit(self.allocator);
    }

    fn deinitBodies(self: *PhysicsService) void {
        var col_it = self.entity_to_collider.valueIterator();
        while (col_it.next()) |cid| self.destroyBackendCollider(cid.*);
        self.entity_to_collider.clearRetainingCapacity();

        var it = self.live_bodies.keyIterator();
        while (it.next()) |id| self.destroyBackendBody(id.*);
        self.live_bodies.clearRetainingCapacity();
        self.entity_to_body.clearRetainingCapacity();
        self.failed_entities.clearRetainingCapacity();
        self.backend_epoch +%= 1;
    }

    fn destroyBackendBody(self: *PhysicsService, body_id: u64) void {
        if (self.hasPluginBackend()) return cabi.hostDestroyBody(&self.slot, body_id);
        if (self.backend) |b| b.vtable.destroy_body(b.context, body_id);
    }

    fn destroyBackendCollider(self: *PhysicsService, collider_id: u64) void {
        if (self.hasPluginBackend()) return cabi.hostDestroyCollider(&self.slot, collider_id);
        if (self.backend) |b| {
            if (b.vtable.destroy_collider) |f| f(b.context, collider_id);
        }
    }

    /// Exclusively registers a Zig backend under `owner_id`.
    /// Rejects registration if another Zig or C-ABI backend is already active.
    pub fn registerBackend(
        self: *PhysicsService,
        owner_id: u64,
        vtable: *const interface.PhysicsBackendVTable,
        backend_ctx: *anyopaque,
    ) capabilities.PhysicsError!void {
        if (owner_id == 0) return error.InvalidBackendOwner;
        if (self.hasBackend()) return error.BackendAlreadyRegistered;
        self.backend = .{
            .owner_id = owner_id,
            .vtable = vtable,
            .context = backend_ctx,
        };
        // Reserve `slot.owner_id` so a dynamic C-ABI plugin cannot overwrite this Zig backend.
        self.slot.owner_id = owner_id;
    }

    /// Unregisters the active Zig backend only if `owner_id` matches the registered owner.
    pub fn unregisterBackend(self: *PhysicsService, owner_id: u64) capabilities.PhysicsError!void {
        if (owner_id == 0) return error.InvalidBackendOwner;
        if (self.backend) |b| {
            if (b.owner_id != owner_id) return error.InvalidBackendOwner;
            self.deinitBodies();
            self.backend = null;
            if (self.slot.owner_id == owner_id and self.slot.vtable == null) {
                self.slot.owner_id = 0;
            }
            return;
        }
        if (self.hasPluginBackend()) {
            if (self.slot.owner_id != owner_id) return error.InvalidBackendOwner;
            self.deinitBodies();
            _ = cabi.detachPlugin(&self.slot, owner_id);
            return;
        }
        return error.MissingPhysicsBackend;
    }

    /// Explicitly replaces any existing Zig backend (destroying live bodies and bumping `backend_epoch`).
    /// Passing null for either `vtable` or `backend_ctx` clears the Zig backend atomically.
    pub fn setBackend(
        self: *PhysicsService,
        vtable: ?*const interface.PhysicsBackendVTable,
        backend_ctx: ?*anyopaque,
    ) void {
        self.deinitBodies();
        if (self.backend) |b| {
            if (self.slot.owner_id == b.owner_id and self.slot.vtable == null) {
                self.slot.owner_id = 0;
            }
        }
        if (vtable != null and backend_ctx != null) {
            self.backend = .{
                .owner_id = DEFAULT_OWNER_ID,
                .vtable = vtable.?,
                .context = backend_ctx.?,
            };
            if (self.slot.vtable == null) {
                self.slot.owner_id = DEFAULT_OWNER_ID;
            }
        } else {
            self.backend = null;
        }
    }

    pub fn hasBackend(self: *const PhysicsService) bool {
        return self.backend != null or self.hasPluginBackend();
    }

    /// True when a dynamic plugin attached a C-ABI backend through `slot`.
    pub fn hasPluginBackend(self: *const PhysicsService) bool {
        return self.slot.vtable != null and self.slot.ctx != null;
    }

    /// Returns the owner ID of the active backend, or `0` in no-op mode.
    pub fn activeOwnerId(self: *const PhysicsService) u64 {
        if (self.hasPluginBackend()) return self.slot.owner_id;
        if (self.backend) |b| return b.owner_id;
        return 0;
    }

    /// Queries the capabilities advertised by the active backend.
    pub fn getCapabilities(self: *const PhysicsService) capabilities.BackendCapabilities {
        if (self.hasPluginBackend()) return cabi.hostCapabilities(&self.slot);
        if (self.backend) |b| return b.vtable.capabilities(b.context);
        return .{};
    }

    /// Returns true if the active backend supports separate `create_collider` calls.
    pub fn supportsSeparateColliders(self: *const PhysicsService) bool {
        if (self.hasPluginBackend()) {
            const vt = self.slot.vtable orelse return false;
            return vt.create_collider != null;
        }
        if (self.backend) |b| return b.vtable.create_collider != null;
        return false;
    }

    /// Returns the authoritative backend body id for `entity`, if one exists in the current epoch.
    pub fn bodyIdFor(self: *const PhysicsService, entity: engine.EntityHandle) ?u64 {
        return self.entity_to_body.get(entity);
    }

    /// Returns the authoritative backend collider id for `entity`, if one exists.
    pub fn colliderIdFor(self: *const PhysicsService, entity: engine.EntityHandle) ?u64 {
        return self.entity_to_collider.get(entity);
    }

    /// Creates a rigid body on the active backend and records the bidirectional mapping.
    pub fn createBody(self: *PhysicsService, desc: interface.BodyDesc) !u64 {
        const id = try self.createBackendBody(desc);
        if (id == 0) return error.BackendFailed;
        errdefer self.destroyBackendBody(id);

        try self.live_bodies.put(self.allocator, id, desc.entity);
        errdefer _ = self.live_bodies.remove(id);

        try self.entity_to_body.put(self.allocator, desc.entity, id);
        return id;
    }

    fn createBackendBody(self: *PhysicsService, desc: interface.BodyDesc) !u64 {
        if (self.hasPluginBackend()) return cabi.hostCreateBody(&self.slot, desc);
        if (self.backend) |b| return b.vtable.create_body(b.context, desc);
        return error.MissingPhysicsBackend;
    }

    /// Destroys a body and any separate collider associated with its entity.
    pub fn destroyBody(self: *PhysicsService, body_id: u64) void {
        if (self.live_bodies.fetchRemove(body_id)) |kv| {
            const entity = kv.value;
            if (self.entity_to_collider.fetchRemove(entity)) |ckv| {
                self.destroyBackendCollider(ckv.value);
            }
            _ = self.entity_to_body.remove(entity);
            self.destroyBackendBody(body_id);
        }
    }

    /// Creates a separate collider attached to `body_id` and records it for `entity`.
    pub fn createCollider(self: *PhysicsService, entity: engine.EntityHandle, body_id: u64, desc: interface.ColliderDesc) !u64 {
        const cid = if (self.hasPluginBackend())
            try cabi.hostCreateCollider(&self.slot, body_id, desc)
        else if (self.backend) |b| blk: {
            const f = b.vtable.create_collider orelse return error.UnsupportedPhysicsCapability;
            break :blk try f(b.context, body_id, desc);
        } else return error.MissingPhysicsBackend;

        errdefer self.destroyBackendCollider(cid);
        try self.entity_to_collider.put(self.allocator, entity, cid);
        return cid;
    }

    /// Destroys the separate collider attached to `entity`, if any.
    pub fn destroyColliderForEntity(self: *PhysicsService, entity: engine.EntityHandle) void {
        if (self.entity_to_collider.fetchRemove(entity)) |kv| {
            self.destroyBackendCollider(kv.value);
        }
    }

    /// Updates mutable body parameters on the backend if supported.
    pub fn updateBody(self: *PhysicsService, body_id: u64, update: interface.BodyUpdate) void {
        if (self.backend) |b| {
            if (b.vtable.update_body) |f| f(b.context, body_id, update);
        }
    }

    /// Updates mutable collider parameters on the backend if supported.
    pub fn updateCollider(self: *PhysicsService, collider_id: u64, update: interface.ColliderUpdate) void {
        if (self.backend) |b| {
            if (b.vtable.update_collider) |f| f(b.context, collider_id, update);
        }
    }

    pub fn setBodyPose(self: *PhysicsService, body_id: u64, pose: interface.BodyPose) void {
        if (self.hasPluginBackend()) return cabi.hostSetPose(&self.slot, body_id, pose);
        if (self.backend) |b| b.vtable.set_pose(b.context, body_id, pose);
    }

    pub fn getBodyPose(self: *const PhysicsService, body_id: u64) ?interface.BodyPose {
        if (self.hasPluginBackend()) return cabi.hostGetPose(&self.slot, body_id);
        if (self.backend) |b| return b.vtable.get_pose(b.context, body_id);
        return null;
    }

    pub fn setBodyVelocity(self: *PhysicsService, body_id: u64, vel: components.Velocity) void {
        if (self.hasPluginBackend()) return cabi.hostSetVelocity(&self.slot, body_id, vel);
        if (self.backend) |b| {
            if (b.vtable.set_velocity) |f| f(b.context, body_id, vel);
        }
    }

    pub fn getBodyVelocity(self: *const PhysicsService, body_id: u64) ?components.Velocity {
        if (self.hasPluginBackend()) return cabi.hostGetVelocity(&self.slot, body_id);
        if (self.backend) |b| {
            if (b.vtable.get_velocity) |f| return f(b.context, body_id);
        }
        return null;
    }

    pub fn applyForce(self: *PhysicsService, body_id: u64, force: [3]f32, torque: [3]f32) void {
        if (self.hasPluginBackend()) return cabi.hostApplyForce(&self.slot, body_id, force, torque);
        if (self.backend) |b| {
            if (b.vtable.apply_force) |f| f(b.context, body_id, force, torque);
        }
    }

    pub fn applyImpulse(self: *PhysicsService, body_id: u64, impulse: [3]f32, angular_impulse: [3]f32) void {
        if (self.hasPluginBackend()) return cabi.hostApplyImpulse(&self.slot, body_id, impulse, angular_impulse);
        if (self.backend) |b| {
            if (b.vtable.apply_impulse) |f| f(b.context, body_id, impulse, angular_impulse);
        }
    }

    /// Convenience helper for gameplay plugins: applies a linear impulse to `entity` if it has a live body.
    pub fn applyEntityImpulse(self: *PhysicsService, entity: engine.EntityHandle, impulse: [3]f32) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const body_id = self.entity_to_body.get(entity) orelse return error.InvalidBodyHandle;
        self.applyImpulse(body_id, impulse, .{ 0, 0, 0 });
    }

    /// Convenience helper for gameplay plugins: applies a linear force to `entity` if it has a live body.
    pub fn applyEntityForce(self: *PhysicsService, entity: engine.EntityHandle, force: [3]f32) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const body_id = self.entity_to_body.get(entity) orelse return error.InvalidBodyHandle;
        self.applyForce(body_id, force, .{ 0, 0, 0 });
    }

    /// Teleports an entity's body directly to `pose` in the backend.
    pub fn teleportEntity(self: *PhysicsService, entity: engine.EntityHandle, pose: interface.BodyPose) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const body_id = self.entity_to_body.get(entity) orelse return error.InvalidBodyHandle;
        self.setBodyPose(body_id, pose);
    }

    pub fn step(self: *PhysicsService, dt: f32) !void {
        const substeps = @max(@as(u32, 1), self.config.simulation_substeps);
        const sub_dt = dt / @as(f32, @floatFromInt(substeps));
        var i: u32 = 0;
        while (i < substeps) : (i += 1) {
            if (self.hasPluginBackend()) {
                try cabi.hostStep(&self.slot, sub_dt, self.config.gravity);
                self.active_step_count += 1;
            } else if (self.backend) |b| {
                try b.vtable.step(b.context, sub_dt, self.config.gravity);
                self.active_step_count += 1;
            }
        }
        self.step_count += 1;
        self.last_dt = dt;
    }

    /// Performs a closest-hit world-space raycast.
    /// Returns `error.MissingPhysicsBackend` if no backend is attached, or
    /// `error.UnsupportedPhysicsCapability` if the backend does not support raycasts.
    pub fn raycast(self: *const PhysicsService, desc: queries.RaycastDesc) capabilities.PhysicsError!?queries.RaycastHit {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const caps = self.getCapabilities();
        if (!caps.raycast) return error.UnsupportedPhysicsCapability;

        if (self.hasPluginBackend()) return cabi.hostRaycast(&self.slot, desc);
        if (self.backend) |b| {
            const f = b.vtable.raycast orelse return error.UnsupportedPhysicsCapability;
            return f(b.context, desc);
        }
        return error.MissingPhysicsBackend;
    }

    /// Performs a multi-hit world-space raycast into a caller-supplied buffer.
    pub fn raycastAll(
        self: *const PhysicsService,
        desc: queries.RaycastDesc,
        out_hits: []queries.RaycastHit,
    ) capabilities.PhysicsError!queries.RaycastAllResult {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const caps = self.getCapabilities();
        if (!caps.raycast) return error.UnsupportedPhysicsCapability;
        if (self.backend) |b| {
            const f = b.vtable.raycast_all orelse return error.UnsupportedPhysicsCapability;
            return f(b.context, desc, out_hits);
        }
        return error.UnsupportedPhysicsCapability;
    }

    /// Finds entities whose colliders overlap a sphere, writing into `out_entities`.
    pub fn overlapSphere(
        self: *const PhysicsService,
        center: [3]f32,
        radius: f32,
        filter: queries.QueryFilter,
        out_entities: []engine.EntityHandle,
    ) capabilities.PhysicsError!queries.OverlapResult {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const caps = self.getCapabilities();
        if (!caps.overlap) return error.UnsupportedPhysicsCapability;
        if (self.backend) |b| {
            const f = b.vtable.overlap_sphere orelse return error.UnsupportedPhysicsCapability;
            return f(b.context, center, radius, filter, out_entities);
        }
        return error.UnsupportedPhysicsCapability;
    }

    /// Drains buffered contact and sensor events from the backend into `out_events`.
    pub fn drainEvents(self: *const PhysicsService, out_events: []events.CollisionEvent) usize {
        if (!self.hasBackend()) return 0;
        if (!self.getCapabilities().collision_events) return 0;
        if (self.backend) |b| {
            if (b.vtable.drain_events) |f| return f(b.context, out_events);
        }
        return 0;
    }

    /// Registers optional solver contact/lifecycle hooks if supported by the backend.
    pub fn setHooks(self: *PhysicsService, hooks: interface.PhysicsHooks) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (!self.getCapabilities().contact_hooks) return error.UnsupportedPhysicsCapability;
        if (self.backend) |b| {
            const f = b.vtable.set_hooks orelse return error.UnsupportedPhysicsCapability;
            f(b.context, hooks);
            return;
        }
        return error.UnsupportedPhysicsCapability;
    }
};
