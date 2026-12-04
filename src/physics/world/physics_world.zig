//! Host-facing `PhysicsService` (`engine.physics/1`) managing exclusive backend
//! ownership, validated descriptors, generational handles, multi-collider registries,
//! substep-invariant forces, multi-owner contact hooks, and capability-checked queries.

const std = @import("std");
const engine = @import("engine");
const scene = @import("scene");
const LocalTransform3D = scene.incremental.LocalTransform3D;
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

/// Reason an entity failed physics body creation/sync in the current epoch.
pub const FailureReason = enum {
    waiting_for_collider,
    invalid_hierarchy_or_scale,
    invalid_descriptor,
    backend_failure,
};

pub const FailedEntityRecord = struct {
    epoch: u32,
    reason: FailureReason,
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
    /// Per-body-id generation counter incremented whenever a native body id is destroyed.
    body_generations: std.AutoHashMapUnmanaged(u64, u32) = .empty,
    /// Authoritative collider entity -> backend collider id map.
    entity_to_collider: std.AutoHashMapUnmanaged(engine.EntityHandle, u64) = .empty,
    /// Authoritative backend collider id -> collider entity map (rejects duplicate backend ids).
    live_colliders: std.AutoHashMapUnmanaged(u64, engine.EntityHandle) = .empty,
    /// Per-collider-id generation counter incremented whenever a native collider id is destroyed.
    collider_generations: std.AutoHashMapUnmanaged(u64, u32) = .empty,
    /// Collider entity -> owning body id so colliders are reaped when their parent body dies.
    collider_to_body: std.AutoHashMapUnmanaged(engine.EntityHandle, u64) = .empty,
    /// Inverse index: owning body id -> list of attached collider entities for O(k) body destruction.
    body_to_colliders: std.AutoHashMapUnmanaged(u64, std.ArrayList(engine.EntityHandle)) = .empty,
    /// Entities whose `createBody` failed in the current epoch, with recoverable reason.
    failed_entities: std.AutoHashMapUnmanaged(engine.EntityHandle, FailedEntityRecord) = .empty,
    /// Entities whose transactional collider rebuild failed and should be retried on subsequent ticks.
    pending_collider_retries: std.AutoHashMapUnmanaged(engine.EntityHandle, void) = .empty,
    /// Last velocity pulled from the solver so gameplay `Velocity` edits can be detected.
    last_solver_velocity: std.AutoHashMapUnmanaged(engine.EntityHandle, components.Velocity) = .empty,
    /// Continuous per-tick forces applied across every substep in `step(dt)`.
    pending_forces: std.AutoHashMapUnmanaged(u64, PendingForce) = .empty,
    /// Reusable dirty sets populated during `physics.sync_in` (avoids per-tick heap churn).
    dirty_bodies: std.AutoHashMapUnmanaged(engine.EntityHandle, void) = .empty,
    dirty_poses: std.AutoHashMapUnmanaged(engine.EntityHandle, void) = .empty,
    dirty_colliders: std.AutoHashMapUnmanaged(engine.EntityHandle, void) = .empty,
    /// Multi-owner contact hooks bridged to the active backend.
    contact_hooks: std.ArrayList(RegisteredContactHook) = .empty,
    next_hook_id: u64 = 1,
    /// Non-destructive per-tick physics event buffer populated by `physics.events`.
    tick_events: std.ArrayList(events.CollisionEvent) = .empty,
    tick_events_overflowed: bool = false,
    dropped_tick_events: usize = 0,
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
    ) capabilities.PhysicsError!PhysicsService {
        try validateBackendVTable(vtable, backend_ctx);
        var svc = PhysicsService.init(allocator);
        svc.backend = .{
            .owner_id = DEFAULT_OWNER_ID,
            .vtable = vtable,
            .context = backend_ctx,
        };
        svc.slot.owner_id = DEFAULT_OWNER_ID;
        return svc;
    }

    /// Binds `slot` host callbacks and `config` to `self` so dynamic C-ABI attach/detach
    /// notifies `PhysicsService` and plugins receive the host's `PhysicsConfig`.
    pub fn bindSlot(self: *PhysicsService) void {
        self.slot.host_ctx = self;
        self.slot.attach_fn = hostSlotAttach;
        self.slot.detach_fn = hostSlotDetach;
        self.slot.config = cabi.Config.fromPhysicsConfig(self.config);
    }

    /// Releases bookkeeping and destroys all bodies/colliders still alive on the backend.
    pub fn deinit(self: *PhysicsService) void {
        self.deinitBodies();
        self.live_bodies.deinit(self.allocator);
        self.entity_to_body.deinit(self.allocator);
        self.body_generations.deinit(self.allocator);
        self.entity_to_collider.deinit(self.allocator);
        self.live_colliders.deinit(self.allocator);
        self.collider_generations.deinit(self.allocator);
        self.collider_to_body.deinit(self.allocator);
        var b2c_it = self.body_to_colliders.valueIterator();
        while (b2c_it.next()) |list| list.deinit(self.allocator);
        self.body_to_colliders.deinit(self.allocator);
        self.failed_entities.deinit(self.allocator);
        self.pending_collider_retries.deinit(self.allocator);
        self.last_solver_velocity.deinit(self.allocator);
        self.pending_forces.deinit(self.allocator);
        self.dirty_bodies.deinit(self.allocator);
        self.dirty_poses.deinit(self.allocator);
        self.dirty_colliders.deinit(self.allocator);
        self.contact_hooks.deinit(self.allocator);
        self.tick_events.deinit(self.allocator);
    }

    fn deinitBodies(self: *PhysicsService) void {
        var col_it = self.entity_to_collider.valueIterator();
        while (col_it.next()) |cid| self.destroyBackendCollider(cid.*);
        self.entity_to_collider.clearRetainingCapacity();
        self.live_colliders.clearRetainingCapacity();
        self.collider_to_body.clearRetainingCapacity();
        var b2c_it = self.body_to_colliders.valueIterator();
        while (b2c_it.next()) |list| list.deinit(self.allocator);
        self.body_to_colliders.clearRetainingCapacity();

        var it = self.live_bodies.keyIterator();
        while (it.next()) |id| self.destroyBackendBody(id.*);
        self.live_bodies.clearRetainingCapacity();
        self.entity_to_body.clearRetainingCapacity();
        // Safe to clear generation maps because `backend_epoch` is bumped below.
        self.body_generations.clearRetainingCapacity();
        self.collider_generations.clearRetainingCapacity();
        self.failed_entities.clearRetainingCapacity();
        self.pending_collider_retries.clearRetainingCapacity();
        self.last_solver_velocity.clearRetainingCapacity();
        self.pending_forces.clearRetainingCapacity();
        self.tick_events.clearRetainingCapacity();
        self.tick_events_overflowed = false;
        self.dropped_tick_events = 0;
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
        if (!cabi.hasRequiredOps(vt, ctx)) return cabi.INCOMPLETE_VTABLE;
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
        self.deinitBodies();
        self.slot.vtable = null;
        self.slot.ctx = null;
        self.slot.owner_id = 0;
        return cabi.OK;
    }

    fn validateBackendVTable(vtable: *const interface.PhysicsBackendVTable, backend_ctx: *anyopaque) capabilities.PhysicsError!void {
        // Inseparable lifecycle and velocity operation groups.
        if ((vtable.create_collider != null) != (vtable.destroy_collider != null)) {
            return error.IncompleteBackendVTable;
        }
        if (vtable.update_collider != null and vtable.create_collider == null) {
            return error.IncompleteBackendVTable;
        }
        if ((vtable.set_velocity != null) != (vtable.get_velocity != null)) {
            return error.IncompleteBackendVTable;
        }
        const caps = vtable.capabilities(backend_ctx);
        if ((caps.raycast and vtable.raycast == null) or
            (caps.overlap and vtable.overlap_sphere == null) or
            ((caps.collision_events or caps.sensors) and vtable.drain_events == null) or
            (caps.contact_hooks and vtable.set_hooks == null))
        {
            return error.IncompleteBackendVTable;
        }
    }

    /// Exclusively registers a Zig backend under `owner_id`.
    /// Rejects registration if another Zig or C-ABI backend is already active,
    /// or if the backend advertises inconsistent capabilities.
    pub fn registerBackend(
        self: *PhysicsService,
        owner_id: u64,
        vtable: *const interface.PhysicsBackendVTable,
        backend_ctx: *anyopaque,
    ) capabilities.PhysicsError!void {
        if (owner_id == 0) return error.InvalidBackendOwner;
        try validateBackendVTable(vtable, backend_ctx);
        self.bindSlot();
        if (self.hasBackend()) return error.BackendAlreadyRegistered;
        self.backend = .{
            .owner_id = owner_id,
            .vtable = vtable,
            .context = backend_ctx,
        };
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

    /// Owner-validated atomic backend replacement: validates the new backend before
    /// tearing down the currently active backend.
    pub fn replaceBackend(
        self: *PhysicsService,
        expected_owner_id: u64,
        new_owner_id: u64,
        vtable: *const interface.PhysicsBackendVTable,
        backend_ctx: *anyopaque,
    ) capabilities.PhysicsError!void {
        if (new_owner_id == 0) return error.InvalidBackendOwner;
        try validateBackendVTable(vtable, backend_ctx);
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

    pub fn hasPluginBackend(self: *const PhysicsService) bool {
        return self.slot.vtable != null and self.slot.ctx != null;
    }

    pub fn activeOwnerId(self: *const PhysicsService) u64 {
        if (self.hasPluginBackend()) return self.slot.owner_id;
        if (self.backend) |b| return b.owner_id;
        return 0;
    }

    pub fn getCapabilities(self: *const PhysicsService) capabilities.BackendCapabilities {
        if (self.hasPluginBackend()) return cabi.hostCapabilities(&self.slot);
        if (self.backend) |b| return b.vtable.capabilities(b.context);
        return .{};
    }

    pub fn supportsSeparateColliders(self: *const PhysicsService) bool {
        if (self.hasPluginBackend()) {
            const vt = self.slot.vtable orelse return false;
            return vt.create_collider != null;
        }
        if (self.backend) |b| return b.vtable.create_collider != null;
        return false;
    }

    /// Validates a generational `PhysicsBodyHandle` against `backend_epoch`, per-id `generation`, and `live_bodies`.
    pub fn validateBodyHandle(self: *const PhysicsService, handle: components.PhysicsBodyHandle) capabilities.PhysicsError!u64 {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (handle.id == 0 or handle.id == components.PhysicsBodyHandle.failed_id or handle.epoch != self.backend_epoch) {
            return error.InvalidBodyHandle;
        }
        if (!self.live_bodies.contains(handle.id)) return error.InvalidBodyHandle;
        const expected_gen = self.body_generations.get(handle.id) orelse 0;
        if (handle.generation != expected_gen) return error.InvalidBodyHandle;
        return handle.id;
    }

    /// Validates a generational `PhysicsColliderHandle` against `backend_epoch`, per-id `generation`, and `live_colliders`.
    pub fn validateColliderHandle(self: *const PhysicsService, handle: components.PhysicsColliderHandle) capabilities.PhysicsError!u64 {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (handle.id == 0 or handle.epoch != self.backend_epoch) return error.InvalidColliderHandle;
        if (!self.live_colliders.contains(handle.id)) return error.InvalidColliderHandle;
        const expected_gen = self.collider_generations.get(handle.id) orelse 0;
        if (handle.generation != expected_gen) return error.InvalidColliderHandle;
        return handle.id;
    }

    /// Returns a current-epoch generational handle for `entity`, if one exists.
    pub fn bodyHandleFor(self: *const PhysicsService, entity: engine.EntityHandle) ?components.PhysicsBodyHandle {
        const id = self.entity_to_body.get(entity) orelse return null;
        return .{
            .id = id,
            .generation = self.body_generations.get(id) orelse 0,
            .epoch = self.backend_epoch,
        };
    }

    /// Returns a current-epoch generational collider handle for `entity`, if one exists.
    pub fn colliderHandleFor(self: *const PhysicsService, entity: engine.EntityHandle) ?components.PhysicsColliderHandle {
        const id = self.entity_to_collider.get(entity) orelse return null;
        return .{
            .id = id,
            .generation = self.collider_generations.get(id) orelse 0,
            .epoch = self.backend_epoch,
        };
    }

    pub fn bodyIdFor(self: *const PhysicsService, entity: engine.EntityHandle) ?u64 {
        return self.entity_to_body.get(entity);
    }

    pub fn colliderIdFor(self: *const PhysicsService, entity: engine.EntityHandle) ?u64 {
        return self.entity_to_collider.get(entity);
    }

    /// Validates `desc`, rejects duplicate entities and duplicate backend ids, and creates a rigid body.
    pub fn createBody(self: *PhysicsService, desc: interface.BodyDesc) !components.PhysicsBodyHandle {
        try validation.validateBodyDesc(desc);
        if (self.entity_to_body.contains(desc.entity)) return error.BodyAlreadyExists;

        const id = try self.createBackendBody(desc);
        if (id == 0 or id == components.PhysicsBodyHandle.failed_id or self.live_bodies.contains(id)) {
            if (id != 0 and id != components.PhysicsBodyHandle.failed_id and !self.live_bodies.contains(id)) {
                self.destroyBackendBody(id);
            }
            return error.BackendFailed;
        }
        errdefer self.destroyBackendBody(id);

        try self.live_bodies.put(self.allocator, id, desc.entity);
        errdefer _ = self.live_bodies.remove(id);

        try self.entity_to_body.put(self.allocator, desc.entity, id);
        errdefer _ = self.entity_to_body.remove(desc.entity);

        const gen = self.body_generations.get(id) orelse 0;
        try self.body_generations.put(self.allocator, id, gen);
        return .{ .id = id, .generation = gen, .epoch = self.backend_epoch };
    }

    fn createBackendBody(self: *PhysicsService, desc: interface.BodyDesc) !u64 {
        if (self.hasPluginBackend()) return cabi.hostCreateBody(&self.slot, desc);
        if (self.backend) |b| return b.vtable.create_body(b.context, desc);
        return error.MissingPhysicsBackend;
    }

    /// Transactional body replacement: creates the new backend body BEFORE destroying `old_body_id`,
    /// preserving the original body if backend creation fails.
    pub fn replaceBodyInternal(self: *PhysicsService, old_body_id: u64, desc: interface.BodyDesc) !components.PhysicsBodyHandle {
        try validation.validateBodyDesc(desc);
        if (!self.live_bodies.contains(old_body_id)) return error.InvalidBodyHandle;

        const new_id = try self.createBackendBody(desc);
        if (new_id == 0 or new_id == components.PhysicsBodyHandle.failed_id or self.live_bodies.contains(new_id)) {
            if (new_id != 0 and new_id != components.PhysicsBodyHandle.failed_id and !self.live_bodies.contains(new_id)) {
                self.destroyBackendBody(new_id);
            }
            return error.BackendFailed;
        }
        errdefer self.destroyBackendBody(new_id);

        try self.live_bodies.put(self.allocator, new_id, desc.entity);
        errdefer _ = self.live_bodies.remove(new_id);

        const gen = self.body_generations.get(new_id) orelse 0;
        try self.body_generations.put(self.allocator, new_id, gen);

        // New body is fully created and registered; now retire the old body safely.
        self.destroyBodyInternal(old_body_id);
        try self.entity_to_body.put(self.allocator, desc.entity, new_id);

        return .{ .id = new_id, .generation = gen, .epoch = self.backend_epoch };
    }

    /// O(k) internal body + child-collider cleanup using `body_to_colliders`.
    pub fn destroyBodyInternal(self: *PhysicsService, body_id: u64) void {
        _ = self.pending_forces.remove(body_id);
        if (self.live_bodies.fetchRemove(body_id)) |kv| {
            const entity = kv.value;
            _ = self.last_solver_velocity.remove(entity);
            _ = self.entity_to_body.remove(entity);
            _ = self.pending_collider_retries.remove(entity);

            const next_gen = (self.body_generations.get(body_id) orelse 0) +% 1;
            self.body_generations.put(self.allocator, body_id, next_gen) catch {};

            if (self.body_to_colliders.fetchRemove(body_id)) |bkv| {
                var list = bkv.value;
                for (list.items) |col_ent| {
                    _ = self.collider_to_body.remove(col_ent);
                    if (self.entity_to_collider.fetchRemove(col_ent)) |ckv| {
                        const cid = ckv.value;
                        _ = self.live_colliders.remove(cid);
                        const c_gen = (self.collider_generations.get(cid) orelse 0) +% 1;
                        self.collider_generations.put(self.allocator, cid, c_gen) catch {};
                        self.destroyBackendCollider(cid);
                    }
                }
                list.deinit(self.allocator);
            }
            self.destroyBackendBody(body_id);
        }
    }

    /// Generational body destruction.
    pub fn destroyBodyHandle(self: *PhysicsService, handle: components.PhysicsBodyHandle) capabilities.PhysicsError!void {
        const id = try self.validateBodyHandle(handle);
        self.destroyBodyInternal(id);
    }

    /// Creates a separate collider attached to `handle` and records it under `entity`.
    pub fn createCollider(
        self: *PhysicsService,
        entity: engine.EntityHandle,
        body_handle: components.PhysicsBodyHandle,
        desc: interface.ColliderDesc,
    ) !components.PhysicsColliderHandle {
        try validation.validateColliderDesc(desc);
        const body_id = try self.validateBodyHandle(body_handle);
        if (self.entity_to_collider.contains(entity)) return error.ColliderAlreadyExists;

        var desc_with_entity = desc;
        if (!desc_with_entity.entity.isValid()) desc_with_entity.entity = entity;

        const cid = if (self.hasPluginBackend())
            try cabi.hostCreateCollider(&self.slot, body_id, desc_with_entity)
        else if (self.backend) |b| blk: {
            const f = b.vtable.create_collider orelse return error.UnsupportedPhysicsCapability;
            break :blk try f(b.context, body_id, desc_with_entity);
        } else return error.MissingPhysicsBackend;

        if (cid == 0 or self.live_colliders.contains(cid)) {
            if (cid != 0 and !self.live_colliders.contains(cid)) self.destroyBackendCollider(cid);
            return error.BackendFailed;
        }
        errdefer self.destroyBackendCollider(cid);

        try self.live_colliders.put(self.allocator, cid, entity);
        errdefer _ = self.live_colliders.remove(cid);
        try self.entity_to_collider.put(self.allocator, entity, cid);
        errdefer _ = self.entity_to_collider.remove(entity);
        try self.collider_to_body.put(self.allocator, entity, body_id);
        errdefer _ = self.collider_to_body.remove(entity);

        const b2c_entry = try self.body_to_colliders.getOrPut(self.allocator, body_id);
        if (!b2c_entry.found_existing) {
            b2c_entry.value_ptr.* = .empty;
        }
        try b2c_entry.value_ptr.append(self.allocator, entity);
        errdefer {
            if (self.body_to_colliders.getPtr(body_id)) |list| {
                if (list.items.len > 0 and std.meta.eql(list.items[list.items.len - 1], entity)) {
                    _ = list.pop();
                }
                if (list.items.len == 0) {
                    if (self.body_to_colliders.fetchRemove(body_id)) |removed| {
                        var mut_list = removed.value;
                        mut_list.deinit(self.allocator);
                    }
                }
            }
        }

        const gen = self.collider_generations.get(cid) orelse 0;
        try self.collider_generations.put(self.allocator, cid, gen);
        return .{ .id = cid, .generation = gen, .epoch = self.backend_epoch };
    }

    /// Destroys the separate collider attached to `entity`, bumping its generation.
    pub fn destroyColliderForEntity(self: *PhysicsService, entity: engine.EntityHandle) void {
        if (self.collider_to_body.fetchRemove(entity)) |bkv| {
            const bid = bkv.value;
            if (self.body_to_colliders.getPtr(bid)) |list| {
                for (list.items, 0..) |ce, i| {
                    if (std.meta.eql(ce, entity)) {
                        _ = list.swapRemove(i);
                        break;
                    }
                }
                if (list.items.len == 0) {
                    var removed = self.body_to_colliders.fetchRemove(bid).?;
                    removed.value.deinit(self.allocator);
                }
            }
        }
        if (self.entity_to_collider.fetchRemove(entity)) |kv| {
            const cid = kv.value;
            _ = self.live_colliders.remove(cid);
            const next_gen = (self.collider_generations.get(cid) orelse 0) +% 1;
            self.collider_generations.put(self.allocator, cid, next_gen) catch {};
            self.destroyBackendCollider(cid);
        }
    }

    pub fn updateBodyInternal(self: *PhysicsService, body_id: u64, update: interface.BodyUpdate) capabilities.PhysicsError!void {
        try validation.validateBodyUpdate(update);
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (self.hasPluginBackend()) return cabi.hostUpdateBody(&self.slot, body_id, update);
        if (self.backend) |b| {
            const f = b.vtable.update_body orelse return error.UnsupportedPhysicsCapability;
            f(b.context, body_id, update);
            return;
        }
        return error.MissingPhysicsBackend;
    }

    pub fn updateBodyHandle(self: *PhysicsService, handle: components.PhysicsBodyHandle, update: interface.BodyUpdate) capabilities.PhysicsError!void {
        const id = try self.validateBodyHandle(handle);
        try self.updateBodyInternal(id, update);
    }

    pub fn updateColliderInternal(self: *PhysicsService, collider_id: u64, update: interface.ColliderUpdate) capabilities.PhysicsError!void {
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

    pub fn updateColliderHandle(self: *PhysicsService, handle: components.PhysicsColliderHandle, update: interface.ColliderUpdate) capabilities.PhysicsError!void {
        const id = try self.validateColliderHandle(handle);
        try self.updateColliderInternal(id, update);
    }

    pub fn setBodyPoseInternal(self: *PhysicsService, body_id: u64, pose: interface.BodyPose) capabilities.PhysicsError!void {
        try validation.validatePose(pose);
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (self.hasPluginBackend()) {
            cabi.hostSetPose(&self.slot, body_id, pose);
            return;
        }
        if (self.backend) |b| {
            b.vtable.set_pose(b.context, body_id, pose);
            return;
        }
        return error.MissingPhysicsBackend;
    }

    pub fn setKinematicTargetInternal(self: *PhysicsService, body_id: u64, pose: interface.BodyPose, dt: f32) capabilities.PhysicsError!void {
        try validation.validatePose(pose);
        try validation.validateDt(dt);
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        if (self.hasPluginBackend()) {
            cabi.hostSetKinematicTarget(&self.slot, body_id, pose, dt);
            return;
        }
        if (self.backend) |b| {
            if (b.vtable.set_kinematic_target) |f| {
                f(b.context, body_id, pose, dt);
            } else {
                b.vtable.set_pose(b.context, body_id, pose);
            }
            return;
        }
        return error.MissingPhysicsBackend;
    }

    pub fn setPoseHandle(self: *PhysicsService, handle: components.PhysicsBodyHandle, pose: interface.BodyPose) capabilities.PhysicsError!void {
        const id = try self.validateBodyHandle(handle);
        try self.setBodyPoseInternal(id, pose);
    }

    pub fn getBodyPoseInternal(self: *const PhysicsService, body_id: u64) ?interface.BodyPose {
        if (self.hasPluginBackend()) return cabi.hostGetPose(&self.slot, body_id);
        if (self.backend) |b| return b.vtable.get_pose(b.context, body_id);
        return null;
    }

    pub fn getPoseHandle(self: *const PhysicsService, handle: components.PhysicsBodyHandle) capabilities.PhysicsError!?interface.BodyPose {
        const id = try self.validateBodyHandle(handle);
        return self.getBodyPoseInternal(id);
    }

    pub fn setBodyVelocityInternal(self: *PhysicsService, body_id: u64, vel: components.Velocity) capabilities.PhysicsError!void {
        try validation.validateVelocity(vel);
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
        try self.setBodyVelocityInternal(id, vel);
    }

    /// Atomically sets velocity on the backend, updates `last_solver_velocity`, and syncs `Velocity` in `world`.
    pub fn setEntityVelocity(self: *PhysicsService, world: *engine.World, entity: engine.EntityHandle, vel: components.Velocity) !void {
        try validation.validateVelocity(vel);
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const body_id = self.entity_to_body.get(entity) orelse return error.InvalidBodyHandle;
        try self.setBodyVelocityInternal(body_id, vel);
        try self.last_solver_velocity.put(self.allocator, entity, vel);
        try world.set(entity, components.Velocity, vel);
    }

    pub fn getBodyVelocityInternal(self: *const PhysicsService, body_id: u64) ?components.Velocity {
        if (self.hasPluginBackend()) return cabi.hostGetVelocity(&self.slot, body_id);
        if (self.backend) |b| {
            if (b.vtable.get_velocity) |f| return f(b.context, body_id);
        }
        return null;
    }

    pub fn getVelocityHandle(self: *const PhysicsService, handle: components.PhysicsBodyHandle) capabilities.PhysicsError!?components.Velocity {
        const id = try self.validateBodyHandle(handle);
        return self.getBodyVelocityInternal(id);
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
    pub fn applyForceInternal(self: *PhysicsService, body_id: u64, force: [3]f32, torque: [3]f32) capabilities.PhysicsError!void {
        try validation.validateVec3Pair(force, torque);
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
        try self.applyForceInternal(id, force, torque);
    }

    pub fn applyImpulseInternal(self: *PhysicsService, body_id: u64, impulse: [3]f32, angular_impulse: [3]f32) capabilities.PhysicsError!void {
        try validation.validateVec3Pair(impulse, angular_impulse);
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
        try self.applyImpulseInternal(id, impulse, angular_impulse);
    }

    /// Applies a linear impulse to `entity`.
    pub fn applyEntityImpulse(self: *PhysicsService, entity: engine.EntityHandle, impulse: [3]f32) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const body_id = self.entity_to_body.get(entity) orelse return error.InvalidBodyHandle;
        try self.applyImpulseInternal(body_id, impulse, .{ 0, 0, 0 });
    }

    /// Applies a linear force to `entity` across all substeps of this tick.
    pub fn applyEntityForce(self: *PhysicsService, entity: engine.EntityHandle, force: [3]f32) capabilities.PhysicsError!void {
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const body_id = self.entity_to_body.get(entity) orelse return error.InvalidBodyHandle;
        try self.applyForceInternal(body_id, force, .{ 0, 0, 0 });
    }

    /// Atomically teleports `entity` in the backend, updates `LocalTransform3D`, and resets
    /// `PhysicsInterpolation` history so neither `sync_in` nor interpolation snaps back.
    pub fn teleport(self: *PhysicsService, world: *engine.World, entity: engine.EntityHandle, pose: interface.BodyPose) !void {
        try validation.validatePose(pose);
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const body_id = self.entity_to_body.get(entity) orelse return error.InvalidBodyHandle;
        try self.setBodyPoseInternal(body_id, pose);
        if (world.get(entity, LocalTransform3D)) |xf| {
            xf.translation = pose.pos;
            xf.rotation = pose.rot;
        }
        if (world.get(entity, components.PhysicsInterpolation)) |interp| {
            interp.previous_pos = pose.pos;
            interp.previous_rot = pose.rot;
            interp.current_pos = pose.pos;
            interp.current_rot = pose.rot;
            interp.interpolated_pos = pose.pos;
            interp.interpolated_rot = pose.rot;
            interp.initialized = true;
        }
    }

    /// Steps the active backend by `dt` split across `config.simulation_substeps`.
    /// Pending continuous forces are cleared even if validation or a substep fails.
    pub fn step(self: *PhysicsService, dt: f32) !void {
        errdefer self.pending_forces.clearRetainingCapacity();
        try validation.validateDt(dt);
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

    fn normalizedRaycastDesc(desc: queries.RaycastDesc) queries.RaycastDesc {
        const d = desc.direction;
        const len = @sqrt(d[0] * d[0] + d[1] * d[1] + d[2] * d[2]);
        var out = desc;
        if (len > 1e-6) {
            out.direction = .{ d[0] / len, d[1] / len, d[2] / len };
        }
        return out;
    }

    pub fn raycast(self: *const PhysicsService, desc: queries.RaycastDesc) capabilities.PhysicsError!?queries.RaycastHit {
        try validation.validateRaycastDesc(desc);
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const caps = self.getCapabilities();
        if (!caps.raycast) return error.UnsupportedPhysicsCapability;
        const norm_desc = normalizedRaycastDesc(desc);

        if (self.hasPluginBackend()) return cabi.hostRaycast(&self.slot, norm_desc);
        if (self.backend) |b| {
            const f = b.vtable.raycast orelse return error.UnsupportedPhysicsCapability;
            return f(b.context, norm_desc);
        }
        return error.MissingPhysicsBackend;
    }

    pub fn raycastAll(
        self: *const PhysicsService,
        desc: queries.RaycastDesc,
        out_hits: []queries.RaycastHit,
    ) capabilities.PhysicsError!queries.RaycastAllResult {
        try validation.validateRaycastDesc(desc);
        if (!self.hasBackend()) return error.MissingPhysicsBackend;
        const caps = self.getCapabilities();
        if (!caps.raycast) return error.UnsupportedPhysicsCapability;
        const norm_desc = normalizedRaycastDesc(desc);

        if (self.hasPluginBackend()) return cabi.hostRaycastAll(&self.slot, norm_desc, out_hits);
        if (self.backend) |b| {
            const f = b.vtable.raycast_all orelse return error.UnsupportedPhysicsCapability;
            return f(b.context, norm_desc, out_hits);
        }
        return error.UnsupportedPhysicsCapability;
    }

    pub fn overlapSphere(
        self: *const PhysicsService,
        center: [3]f32,
        radius: f32,
        filter: queries.QueryFilter,
        out_entities: []engine.EntityHandle,
    ) capabilities.PhysicsError!queries.OverlapResult {
        try validation.validateOverlapSphere(center, radius);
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

    pub fn drainEvents(self: *const PhysicsService, out_events: []events.CollisionEvent) usize {
        if (!self.hasBackend() or out_events.len == 0) return 0;
        const caps = self.getCapabilities();
        if (!caps.collision_events and !caps.sensors) return 0;
        if (self.hasPluginBackend()) return cabi.hostDrainEvents(&self.slot, out_events);
        if (self.backend) |b| {
            if (b.vtable.drain_events) |f| {
                const raw = f(b.context, out_events);
                return @min(raw, out_events.len);
            }
        }
        return 0;
    }

    /// Discards queued backend events in O(1) when supported, returning the number dropped if known.
    pub fn clearEvents(self: *const PhysicsService) ?usize {
        if (!self.hasBackend()) return 0;
        if (self.hasPluginBackend()) return cabi.hostClearEvents(&self.slot);
        if (self.backend) |b| {
            if (b.vtable.clear_events) |f| return f(b.context);
        }
        return null;
    }

    /// Non-destructive view of physics events recorded during the latest fixed tick (`.fixed_update`).
    /// Frame-update consumers should subscribe to `EventBus` (`physics.collision`, `physics.sensor_entered`, etc.).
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

    /// Registers a contact hook using the active plugin owner from `app.requirePluginRegistrationOwner()`
    /// and binds cleanup to `app.registerPluginCleanup` (runs during plugin cleanup/rollback).
    pub fn registerContactHookForApp(
        self: *PhysicsService,
        app: *engine.App,
        hook: interface.ContactHook,
    ) !interface.ContactHookHandle {
        const owner_id = try app.requirePluginRegistrationOwner();
        const handle = try self.registerContactHook(owner_id, hook);
        errdefer self.unregisterContactHook(handle) catch {};
        try app.registerPluginCleanup(self, cleanupPluginHooks);
        return handle;
    }

    fn cleanupPluginHooks(raw_self: *anyopaque, owner_id: u64) void {
        const self: *PhysicsService = @ptrCast(@alignCast(raw_self));
        _ = self.unregisterContactHooksByOwner(owner_id);
    }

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
};
