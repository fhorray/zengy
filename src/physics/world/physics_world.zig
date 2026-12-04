//! Host-facing `PhysicsService` (`engine.physics/1`) managing exclusive backend
//! ownership, validated descriptors, generational handles, multi-collider registries,
//! substep-invariant forces, multi-owner contact hooks, and capability-checked queries.

const std = @import("std");
const engine = @import("engine");
const capabilities = @import("../capabilities.zig");
const components = @import("../components.zig");
const config_mod = @import("../config.zig");
const validation = @import("../validation.zig");
const events = @import("../collision/events.zig");
const queries = @import("../queries/queries.zig");
const interface = @import("../backend/interface.zig");
const cabi = @import("../backend/cabi.zig");

/// Default owner ID used when callers invoke `initWithBackend`.
pub const DEFAULT_OWNER_ID: u64 = 1;

const PendingForce = struct {
    force: [3]f32,
    torque: [3]f32,
};

const RegisteredContactHook = struct {
    id: u64,
    owner_id: u64,
    hook: interface.ContactHook,
};

/// Host-facing physics service (`engine.physics/1`).
pub const PhysicsService = struct {
    allocator: std.mem.Allocator,
    config: config_mod.PhysicsConfig = .{},
    backend: ?interface.BackendInstance = null,
    /// C-ABI attachment point for dynamically loaded plugins. Bound to `self` via `bindSlot()`.
    slot: cabi.Slot = .{},
    step_count: u64 = 0,
    active_step_count: u64 = 0,
    last_dt: f32 = 0,
    /// Authoritative body id -> owning entity map.
    live_bodies: std.AutoHashMapUnmanaged(u64, engine.EntityHandle) = .empty,
    /// Authoritative entity -> body id map (visible immediately within the same stage).
    entity_to_body: std.AutoHashMapUnmanaged(engine.EntityHandle, u64) = .empty,
    /// Authoritative collider entity -> backend collider id map (supports both self and `ColliderOf` entities).
    entity_to_collider: std.AutoHashMapUnmanaged(engine.EntityHandle, u64) = .empty,
    /// Collider entity -> owning body id so colliders are reaped when their parent body dies.
    collider_to_body: std.AutoHashMapUnmanaged(engine.EntityHandle, u64) = .empty,
    /// Entities whose `createBody` failed in the current epoch so we do not retry every tick.
    failed_entities: std.AutoHashMapUnmanaged(engine.EntityHandle, u32) = .empty,
    /// Last velocity pulled from the solver so gameplay `Velocity` edits can be detected.
    last_solver_velocity: std.AutoHashMapUnmanaged(engine.EntityHandle, components.Velocity) = .empty,
    /// Continuous per-tick forces applied across every substep in `step(dt)`.
    pending_forces: std.AutoHashMapUnmanaged(u64, PendingForce) = .empty,
    /// Multi-owner contact hooks bridged to the active backend.
    contact_hooks: std.ArrayList(RegisteredContactHook) = .empty,
    next_hook_id: u64 = 1,
    /// Non-destructive per-tick physics event buffer populated by `physics.events`.
    tick_events: std.ArrayList(events.CollisionEvent) = .empty,
    /// Bumped whenever the backend changes or detaches; invalidates handles from the previous backend.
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

    /// Binds `slot` host callbacks to `self` so dynamic C-ABI attach/detach notifies `PhysicsService`.
    pub fn bindSlot(self: *PhysicsService) void {
        self.slot.host_ctx = self;
        self.slot.attach_fn = hostSlotAttach;
        self.slot.detach_fn = hostSlotDetach;
    }

    /// Releases bookkeeping and destroys all bodies/colliders still alive on the backend.
    pub fn deinit(self: *PhysicsService) void {
        self.deinitBodies();
        self.live_bodies.deinit(self.allocator);
        self.entity_to_body.deinit(self.allocator);
        self.entity_to_collider.deinit(self.allocator);
        self.collider_to_body.deinit(self.allocator);
        self.failed_entities.deinit(self.allocator);
        self.last_solver_velocity.deinit(self.allocator);
        self.pending_forces.deinit(self.allocator);
        self.contact_hooks.deinit(self.allocator);
        self.tick_events.deinit(self.allocator);
    }

    fn deinitBodies(self: *PhysicsService) void {
        var col_it = self.entity_to_collider.valueIterator();
        while (col_it.next()) |cid| self.destroyBackendCollider(cid.*);
        self.entity_to_collider.clearRetainingCapacity();
        self.collider_to_body.clearRetainingCapacity();

        var it = self.live_bodies.keyIterator();
        while (it.next()) |id| self.destroyBackendBody(id.*);
        self.live_bodies.clearRetainingCapacity();
        self.entity_to_body.clearRetainingCapacity();
        self.failed_entities.clearRetainingCapacity();
        self.last_solver_velocity.clearRetainingCapacity();
        self.pending_forces.clearRetainingCapacity();
        self.tick_events.clearRetainingCapacity();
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

    fn hostSlotAttach(raw_self: *anyopaque, owner_id: u64, vt: *const cabi.Backend, ctx: *anyopaque) callconv(.c) i32 {
        const self: *PhysicsService = @ptrCast(@alignCast(raw_self));
        if (owner_id == 0) return cabi.INVALID_OWNER;
        if (!cabi.isCompatible(vt)) return cabi.FAILED;
        if (!cabi.hasRequiredOps(vt)) return cabi.INCOMPLETE_VTABLE;
        if (self.hasBackend() or self.slot.owner_id != 0) return cabi.ALREADY_ATTACHED;
        self.slot.owner_id = owner_id;
        self.slot.vtable = vt;
        self.slot.ctx = ctx;
        return cabi.OK;
    }

    fn hostSlotDetach(raw_self: *anyopaque, owner_id: u64) callconv(.c) i32 {
        const self: *PhysicsService = @ptrCast(@alignCast(raw_self));
        if (owner_id == 0 or self.slot.owner_id != owner_id or !self.hasPluginBackend()) {
            return cabi.INVALID_OWNER;
        }
        // Destroy all live bodies/colliders and bump `backend_epoch` BEFORE plugin deinit runs.
        self.deinitBodies();
        self.slot.vtable = null;
        self.slot.ctx = null;
        self.slot.owner_id = 0;
        return cabi.OK;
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
        self.bindSlot();
        if (self.hasBackend()) return error.BackendAlreadyRegistered;
        self.backend = .{
            .owner_id = owner_id,
            .vtable = vtable,
            .context = backend_ctx,
        };
        // Reserve `slot.owner_id` so a dynamic C-ABI plugin cannot overwrite this Zig backend.
        self.slot.owner_id = owner_id;
        self.syncCompositeHooks();
    }

    /// Unregisters the active Zig or C-ABI backend only if `owner_id` matches the registered owner.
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
            self.slot.vtable = null;
            self.slot.ctx = null;
            self.slot.owner_id = 0;
            return;
        }
        return error.MissingPhysicsBackend;
    }

    /// Owner-validated backend replacement: verifies `expected_owner_id` owns the current backend
    /// (or `expected_owner_id == 0` when none is registered), cleans up old bodies, and installs
    /// the new backend under `new_owner_id`.
    pub fn replaceBackend(
        self: *PhysicsService,
        expected_owner_id: u64,
        new_owner_id: u64,
        vtable: *const interface.PhysicsBackendVTable,
        backend_ctx: *anyopaque,
    ) capabilities.PhysicsError!void {
        if (new_owner_id == 0) return error.InvalidBackendOwner;
        if (self.hasBackend()) {
            if (self.activeOwnerId() != expected_owner_id) return error.InvalidBackendOwner;
            try self.unregisterBackend(expected_owner_id);
        } else if (expected_owner_id != 0) {
            return error.MissingPhysicsBackend;
        }
        try self.registerBackend(new_owner_id, vtable, backend_ctx);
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

    /// Validates a generational `PhysicsBodyHandle` against the active epoch and live map.
    pub fn validateBodyHandle(self: *const PhysicsService, handle: components.PhysicsBodyHandle) capabilities.PhysicsError!u64 {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (handle.id == 0 or handle.id == components.PhysicsBodyHandle.failed_id or handle.epoch != self.backend_epoch) {
            return error.InvalidBodyHandle;
        }
        if (!self.live_bodies.contains(handle.id)) return error.InvalidBodyHandle;
        return handle.id;
    }

    /// Returns a current-epoch generational handle for `entity`, if one exists.
    pub fn bodyHandleFor(self: *const PhysicsService, entity: engine.EntityHandle) ?components.PhysicsBodyHandle {
        const id = self.entity_to_body.get(entity) orelse return null;
        return .{ .id = id, .epoch = self.backend_epoch };
    }

    /// Returns the authoritative backend body id for `entity`, if one exists in the current epoch.
    pub fn bodyIdFor(self: *const PhysicsService, entity: engine.EntityHandle) ?u64 {
        return self.entity_to_body.get(entity);
    }

    /// Returns the authoritative backend collider id for `entity`, if one exists.
    pub fn colliderIdFor(self: *const PhysicsService, entity: engine.EntityHandle) ?u64 {
        return self.entity_to_collider.get(entity);
    }

    /// Validates `desc`, rejects duplicate bodies for `desc.entity`, and creates a rigid body.
    pub fn createBody(self: *PhysicsService, desc: interface.BodyDesc) !u64 {
        try validation.validateBodyDesc(desc);
        if (self.entity_to_body.contains(desc.entity)) return error.BodyAlreadyExists;

        const id = try self.createBackendBody(desc);
        if (id == 0 or id == components.PhysicsBodyHandle.failed_id) {
            if (id != 0 and id != components.PhysicsBodyHandle.failed_id) self.destroyBackendBody(id);
            return error.BackendFailed;
        }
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

    /// Destroys a body and every collider (self or `ColliderOf` child) associated with it.
    pub fn destroyBody(self: *PhysicsService, body_id: u64) void {
        _ = self.pending_forces.remove(body_id);
        if (self.live_bodies.fetchRemove(body_id)) |kv| {
            const entity = kv.value;
            _ = self.last_solver_velocity.remove(entity);
            _ = self.entity_to_body.remove(entity);

            // Destroy all colliders bound to `body_id` (both primary and `ColliderOf` children).
            var doomed_cols: std.ArrayList(engine.EntityHandle) = .empty;
            defer doomed_cols.deinit(self.allocator);
            var cit = self.collider_to_body.iterator();
            while (cit.next()) |entry| {
                if (entry.value_ptr.* == body_id) {
                    doomed_cols.append(self.allocator, entry.key_ptr.*) catch {};
                }
            }
            for (doomed_cols.items) |col_ent| {
                self.destroyColliderForEntity(col_ent);
            }
            self.destroyBackendBody(body_id);
        }
    }

    /// Generational variant of `destroyBody`.
    pub fn destroyBodyHandle(self: *PhysicsService, handle: components.PhysicsBodyHandle) capabilities.PhysicsError!void {
        const id = try self.validateBodyHandle(handle);
        self.destroyBody(id);
    }

    /// Creates a separate collider attached to `body_id` and records it under `entity`.
    pub fn createCollider(self: *PhysicsService, entity: engine.EntityHandle, body_id: u64, desc: interface.ColliderDesc) !u64 {
        try validation.validateColliderDesc(desc);
        if (!self.live_bodies.contains(body_id)) return error.InvalidBodyHandle;
        if (self.entity_to_collider.contains(entity)) return error.ColliderAlreadyExists;

        const cid = if (self.hasPluginBackend())
            try cabi.hostCreateCollider(&self.slot, body_id, desc)
        else if (self.backend) |b| blk: {
            const f = b.vtable.create_collider orelse return error.UnsupportedPhysicsCapability;
            break :blk try f(b.context, body_id, desc);
        } else return error.MissingPhysicsBackend;

        errdefer self.destroyBackendCollider(cid);
        try self.entity_to_collider.put(self.allocator, entity, cid);
        errdefer _ = self.entity_to_collider.remove(entity);
        try self.collider_to_body.put(self.allocator, entity, body_id);
        return cid;
    }

    /// Destroys the separate collider attached to `entity`, if any.
    pub fn destroyColliderForEntity(self: *PhysicsService, entity: engine.EntityHandle) void {
        _ = self.collider_to_body.remove(entity);
        if (self.entity_to_collider.fetchRemove(entity)) |kv| {
            self.destroyBackendCollider(kv.value);
        }
    }

    /// Updates mutable body parameters on the backend, returning `UnsupportedPhysicsCapability` if absent.
    pub fn updateBody(self: *PhysicsService, body_id: u64, update: interface.BodyUpdate) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (self.hasPluginBackend()) return cabi.hostUpdateBody(&self.slot, body_id, update);
        if (self.backend) |b| {
            const f = b.vtable.update_body orelse return error.UnsupportedPhysicsCapability;
            f(b.context, body_id, update);
            return;
        }
        return error.MissingPhysicsBackend;
    }

    /// Updates mutable collider parameters on the backend, returning `UnsupportedPhysicsCapability` if absent.
    pub fn updateCollider(self: *PhysicsService, collider_id: u64, update: interface.ColliderUpdate) capabilities.PhysicsError!void {
        try validation.validateColliderUpdate(update);
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (self.hasPluginBackend()) return cabi.hostUpdateCollider(&self.slot, collider_id, update);
        if (self.backend) |b| {
            const f = b.vtable.update_collider orelse return error.UnsupportedPhysicsCapability;
            f(b.context, collider_id, update);
            return;
        }
        return error.MissingPhysicsBackend;
    }

    pub fn setBodyPose(self: *PhysicsService, body_id: u64, pose: interface.BodyPose) void {
        if (self.hasPluginBackend()) return cabi.hostSetPose(&self.slot, body_id, pose);
        if (self.backend) |b| b.vtable.set_pose(b.context, body_id, pose);
    }

    pub fn setPoseHandle(self: *PhysicsService, handle: components.PhysicsBodyHandle, pose: interface.BodyPose) capabilities.PhysicsError!void {
        const id = try self.validateBodyHandle(handle);
        self.setBodyPose(id, pose);
    }

    pub fn getBodyPose(self: *const PhysicsService, body_id: u64) ?interface.BodyPose {
        if (self.hasPluginBackend()) return cabi.hostGetPose(&self.slot, body_id);
        if (self.backend) |b| return b.vtable.get_pose(b.context, body_id);
        return null;
    }

    pub fn getPoseHandle(self: *const PhysicsService, handle: components.PhysicsBodyHandle) capabilities.PhysicsError!?interface.BodyPose {
        const id = try self.validateBodyHandle(handle);
        return self.getBodyPose(id);
    }

    pub fn setBodyVelocity(self: *PhysicsService, body_id: u64, vel: components.Velocity) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (self.hasPluginBackend()) return cabi.hostSetVelocity(&self.slot, body_id, vel);
        if (self.backend) |b| {
            const f = b.vtable.set_velocity orelse return error.UnsupportedPhysicsCapability;
            f(b.context, body_id, vel);
            return;
        }
        return error.MissingPhysicsBackend;
    }

    pub fn setVelocityHandle(self: *PhysicsService, handle: components.PhysicsBodyHandle, vel: components.Velocity) capabilities.PhysicsError!void {
        const id = try self.validateBodyHandle(handle);
        try self.setBodyVelocity(id, vel);
    }

    /// Explicit gameplay helper to set an entity's velocity immediately.
    pub fn setEntityVelocity(self: *PhysicsService, entity: engine.EntityHandle, vel: components.Velocity) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const body_id = self.entity_to_body.get(entity) orelse return error.InvalidBodyHandle;
        try self.setBodyVelocity(body_id, vel);
        self.last_solver_velocity.put(self.allocator, entity, vel) catch {};
    }

    pub fn getBodyVelocity(self: *const PhysicsService, body_id: u64) ?components.Velocity {
        if (self.hasPluginBackend()) return cabi.hostGetVelocity(&self.slot, body_id);
        if (self.backend) |b| {
            if (b.vtable.get_velocity) |f| return f(b.context, body_id);
        }
        return null;
    }

    pub fn getVelocityHandle(self: *const PhysicsService, handle: components.PhysicsBodyHandle) capabilities.PhysicsError!?components.Velocity {
        const id = try self.validateBodyHandle(handle);
        return self.getBodyVelocity(id);
    }

    fn dispatchBackendForce(self: *PhysicsService, body_id: u64, force: [3]f32, torque: [3]f32) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (self.hasPluginBackend()) return cabi.hostApplyForce(&self.slot, body_id, force, torque);
        if (self.backend) |b| {
            const f = b.vtable.apply_force orelse return error.UnsupportedPhysicsCapability;
            f(b.context, body_id, force, torque);
            return;
        }
        return error.MissingPhysicsBackend;
    }

    /// Queues a continuous force/torque for the current tick so it acts across all substeps.
    pub fn applyForce(self: *PhysicsService, body_id: u64, force: [3]f32, torque: [3]f32) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (!self.live_bodies.contains(body_id)) return error.InvalidBodyHandle;
        if (self.hasPluginBackend()) {
            const vt = self.slot.vtable orelse return error.MissingPhysicsBackend;
            if (vt.apply_force == null) return error.UnsupportedPhysicsCapability;
        } else if (self.backend) |b| {
            if (b.vtable.apply_force == null) return error.UnsupportedPhysicsCapability;
        }
        const entry = self.pending_forces.getOrPut(self.allocator, body_id) catch return error.BackendFailed;
        if (!entry.found_existing) {
            entry.value_ptr.* = .{ .force = force, .torque = torque };
        } else {
            entry.value_ptr.force[0] += force[0];
            entry.value_ptr.force[1] += force[1];
            entry.value_ptr.force[2] += force[2];
            entry.value_ptr.torque[0] += torque[0];
            entry.value_ptr.torque[1] += torque[1];
            entry.value_ptr.torque[2] += torque[2];
        }
    }

    pub fn applyForceHandle(self: *PhysicsService, handle: components.PhysicsBodyHandle, force: [3]f32, torque: [3]f32) capabilities.PhysicsError!void {
        const id = try self.validateBodyHandle(handle);
        try self.applyForce(id, force, torque);
    }

    pub fn applyImpulse(self: *PhysicsService, body_id: u64, impulse: [3]f32, angular_impulse: [3]f32) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (!self.live_bodies.contains(body_id)) return error.InvalidBodyHandle;
        if (self.hasPluginBackend()) return cabi.hostApplyImpulse(&self.slot, body_id, impulse, angular_impulse);
        if (self.backend) |b| {
            const f = b.vtable.apply_impulse orelse return error.UnsupportedPhysicsCapability;
            f(b.context, body_id, impulse, angular_impulse);
            return;
        }
        return error.MissingPhysicsBackend;
    }

    pub fn applyImpulseHandle(self: *PhysicsService, handle: components.PhysicsBodyHandle, impulse: [3]f32, angular_impulse: [3]f32) capabilities.PhysicsError!void {
        const id = try self.validateBodyHandle(handle);
        try self.applyImpulse(id, impulse, angular_impulse);
    }

    /// Convenience helper for gameplay plugins: applies a linear impulse to `entity` if it has a live body.
    pub fn applyEntityImpulse(self: *PhysicsService, entity: engine.EntityHandle, impulse: [3]f32) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const body_id = self.entity_to_body.get(entity) orelse return error.InvalidBodyHandle;
        try self.applyImpulse(body_id, impulse, .{ 0, 0, 0 });
    }

    /// Convenience helper for gameplay plugins: applies a linear force to `entity` across all substeps of this tick.
    pub fn applyEntityForce(self: *PhysicsService, entity: engine.EntityHandle, force: [3]f32) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const body_id = self.entity_to_body.get(entity) orelse return error.InvalidBodyHandle;
        try self.applyForce(body_id, force, .{ 0, 0, 0 });
    }

    /// Teleports an entity's body directly to `pose` in the backend.
    pub fn teleportEntity(self: *PhysicsService, entity: engine.EntityHandle, pose: interface.BodyPose) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const body_id = self.entity_to_body.get(entity) orelse return error.InvalidBodyHandle;
        self.setBodyPose(body_id, pose);
    }

    /// Steps the active backend by `dt` split across `config.simulation_substeps`.
    /// Pending continuous forces are re-submitted before each substep and cleared afterward.
    pub fn step(self: *PhysicsService, dt: f32) !void {
        try validation.validateConfig(self.config);
        const substeps = self.config.simulation_substeps;
        const sub_dt = dt / @as(f32, @floatFromInt(substeps));
        var i: u32 = 0;
        while (i < substeps) : (i += 1) {
            if (self.hasBackend()) {
                var fit = self.pending_forces.iterator();
                while (fit.next()) |entry| {
                    try self.dispatchBackendForce(entry.key_ptr.*, entry.value_ptr.force, entry.value_ptr.torque);
                }
            }
            if (self.hasPluginBackend()) {
                try cabi.hostStep(&self.slot, sub_dt, self.config.gravity);
                self.active_step_count += 1;
            } else if (self.backend) |b| {
                try b.vtable.step(b.context, sub_dt, self.config.gravity);
                self.active_step_count += 1;
            }
        }
        self.pending_forces.clearRetainingCapacity();
        self.step_count += 1;
        self.last_dt = dt;
    }

    /// Performs a closest-hit world-space raycast.
    pub fn raycast(self: *const PhysicsService, desc: queries.RaycastDesc) capabilities.PhysicsError!?queries.RaycastHit {
        try validation.validateRaycastDesc(desc);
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
        try validation.validateRaycastDesc(desc);
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const caps = self.getCapabilities();
        if (!caps.raycast) return error.UnsupportedPhysicsCapability;

        if (self.hasPluginBackend()) return cabi.hostRaycastAll(&self.slot, desc, out_hits);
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
        if (!std.math.isFinite(radius) or radius < 0) return error.InvalidDescriptor;
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const caps = self.getCapabilities();
        if (!caps.overlap) return error.UnsupportedPhysicsCapability;

        if (self.hasPluginBackend()) return cabi.hostOverlapSphere(&self.slot, center, radius, filter, out_entities);
        if (self.backend) |b| {
            const f = b.vtable.overlap_sphere orelse return error.UnsupportedPhysicsCapability;
            return f(b.context, center, radius, filter, out_entities);
        }
        return error.UnsupportedPhysicsCapability;
    }

    /// Drains buffered contact and sensor events from the backend into `out_events`,
    /// clamping invalid counts returned by external backends.
    pub fn drainEvents(self: *const PhysicsService, out_events: []events.CollisionEvent) usize {
        if (!self.hasBackend() or out_events.len == 0) return 0;
        if (!self.getCapabilities().collision_events) return 0;
        if (self.hasPluginBackend()) return cabi.hostDrainEvents(&self.slot, out_events);
        if (self.backend) |b| {
            if (b.vtable.drain_events) |f| {
                const raw = f(b.context, out_events);
                return @min(raw, out_events.len);
            }
        }
        return 0;
    }

    /// Non-destructive view of all physics collision/sensor events recorded during the latest tick.
    /// Safe to read from `physics.after_step`, `.update`, and render systems without stealing events.
    pub fn tickEvents(self: *const PhysicsService) []const events.CollisionEvent {
        return self.tick_events.items;
    }

    /// Registers a multi-owner contact hook. Removed automatically via `unregisterContactHooksByOwner`.
    pub fn registerContactHook(
        self: *PhysicsService,
        owner_id: u64,
        hook: interface.ContactHook,
    ) capabilities.PhysicsError!interface.ContactHookHandle {
        if (owner_id == 0) return error.InvalidBackendOwner;
        if (self.hasBackend() and !self.getCapabilities().contact_hooks) {
            return error.UnsupportedPhysicsCapability;
        }
        const id = self.next_hook_id;
        self.next_hook_id += 1;
        self.contact_hooks.append(self.allocator, .{
            .id = id,
            .owner_id = owner_id,
            .hook = hook,
        }) catch return error.BackendFailed;
        self.syncCompositeHooks();
        return .{ .id = id, .owner_id = owner_id };
    }

    /// Unregisters a previously registered contact hook, checking owner match.
    pub fn unregisterContactHook(self: *PhysicsService, handle: interface.ContactHookHandle) capabilities.PhysicsError!void {
        for (self.contact_hooks.items, 0..) |entry, idx| {
            if (entry.id == handle.id) {
                if (entry.owner_id != handle.owner_id) return error.InvalidBackendOwner;
                _ = self.contact_hooks.orderedRemove(idx);
                self.syncCompositeHooks();
                return;
            }
        }
        return error.HookNotFound;
    }

    /// Unregisters every contact hook owned by `owner_id`.
    pub fn unregisterContactHooksByOwner(self: *PhysicsService, owner_id: u64) usize {
        var removed: usize = 0;
        var i: usize = 0;
        while (i < self.contact_hooks.items.len) {
            if (self.contact_hooks.items[i].owner_id == owner_id) {
                _ = self.contact_hooks.orderedRemove(i);
                removed += 1;
            } else {
                i += 1;
            }
        }
        if (removed > 0) self.syncCompositeHooks();
        return removed;
    }

    fn compositeFilterContact(raw_ctx: *anyopaque, a: engine.EntityHandle, b: engine.EntityHandle) bool {
        const self: *const PhysicsService = @ptrCast(@alignCast(raw_ctx));
        for (self.contact_hooks.items) |entry| {
            if (entry.hook.filter_contact) |f| {
                const ctx = entry.hook.context orelse raw_ctx;
                if (!f(ctx, a, b)) return false;
            }
        }
        return true;
    }

    fn compositeModifyContact(raw_ctx: *anyopaque, a: engine.EntityHandle, b: engine.EntityHandle, normal: *[3]f32) void {
        const self: *const PhysicsService = @ptrCast(@alignCast(raw_ctx));
        for (self.contact_hooks.items) |entry| {
            if (entry.hook.modify_contact) |f| {
                const ctx = entry.hook.context orelse raw_ctx;
                f(ctx, a, b, normal);
            }
        }
    }

    fn syncCompositeHooks(self: *PhysicsService) void {
        if (!self.hasBackend() or !self.getCapabilities().contact_hooks) return;
        if (self.backend) |b| {
            if (b.vtable.set_hooks) |f| {
                if (self.contact_hooks.items.len == 0) {
                    f(b.context, .{});
                } else {
                    f(b.context, .{
                        .filter_contact = compositeFilterContact,
                        .modify_contact = compositeModifyContact,
                        .context = self,
                    });
                }
            }
        }
    }

    /// Registers raw backend hooks directly when supported.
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
