//! Stable C ABI (v3) between the engine and dynamically loaded physics backend plugins.
//!
//! Everything crossing a shared-library boundary uses `extern` types and explicit status codes.
//! Handshake: the host registers `engine.physics.backend` v3 whose API is a `Slot` carrying the
//! host's `Config` and host-controlled attach/detach callbacks.

const std = @import("std");
const engine = @import("engine");
const capabilities = @import("../capabilities.zig");
const components = @import("../components.zig");
const config_mod = @import("../config.zig");
const events = @import("../collision/events.zig");
const queries = @import("../queries/queries.zig");
const interface = @import("interface.zig");

/// Bump when any extern type below changes layout or semantics.
pub const ABI_VERSION: u32 = 4;

/// Capability the host registers (major version 4) and plugins request.
pub const CAPABILITY = "engine.physics.backend";

/// Explicit status codes returned by C-ABI backend callbacks and attachment helpers.
pub const Status = enum(i32) {
    ok = 0,
    failed = 1,
    unsupported = 2,
    invalid_handle = 3,
    already_attached = 4,
    invalid_owner = 5,
    incomplete_vtable = 6,
    _,
};

pub const OK: i32 = @intFromEnum(Status.ok);
pub const FAILED: i32 = @intFromEnum(Status.failed);
pub const UNSUPPORTED: i32 = @intFromEnum(Status.unsupported);
pub const INVALID_HANDLE: i32 = @intFromEnum(Status.invalid_handle);
pub const ALREADY_ATTACHED: i32 = @intFromEnum(Status.already_attached);
pub const INVALID_OWNER: i32 = @intFromEnum(Status.invalid_owner);
pub const INCOMPLETE_VTABLE: i32 = @intFromEnum(Status.incomplete_vtable);

pub const Config = extern struct {
    gravity: [3]f32 = .{ 0.0, -9.81, 0.0 },
    max_bodies: u32 = 16_384,
    max_body_pairs: u32 = 65_536,
    max_contact_constraints: u32 = 16_384,
    simulation_substeps: u32 = 1,
    worker_threads: u32 = 0,
    temporary_memory_bytes: usize = 16 * 1024 * 1024,
    interpolation: u8 = 1,
    sleeping: u8 = 1,
    reserved: [6]u8 = .{ 0, 0, 0, 0, 0, 0 },

    pub fn fromPhysicsConfig(cfg: config_mod.PhysicsConfig) Config {
        return .{
            .gravity = cfg.gravity,
            .max_bodies = cfg.max_bodies,
            .max_body_pairs = cfg.max_body_pairs,
            .max_contact_constraints = cfg.max_contact_constraints,
            .simulation_substeps = cfg.simulation_substeps,
            .worker_threads = cfg.worker_threads orelse 0,
            .temporary_memory_bytes = cfg.temporary_memory_bytes,
            .interpolation = @intFromBool(cfg.interpolation),
            .sleeping = @intFromBool(cfg.sleeping),
        };
    }

    pub fn toPhysicsConfig(self: Config) config_mod.PhysicsConfig {
        return .{
            .gravity = self.gravity,
            .max_bodies = self.max_bodies,
            .max_body_pairs = self.max_body_pairs,
            .max_contact_constraints = self.max_contact_constraints,
            .simulation_substeps = self.simulation_substeps,
            .worker_threads = if (self.worker_threads == 0) null else self.worker_threads,
            .temporary_memory_bytes = self.temporary_memory_bytes,
            .interpolation = self.interpolation != 0,
            .sleeping = self.sleeping != 0,
        };
    }
};

pub const Transform = extern struct {
    pos: [3]f32,
    /// Unit quaternion `(x, y, z, w)`.
    rot: [4]f32,
};

pub const ColliderDesc = extern struct {
    entity: u64 = @bitCast(engine.EntityHandle.invalid),
    /// 0 = box, 1 = sphere, 2 = capsule.
    shape_kind: u8,
    is_sensor: u8,
    reserved: [2]u8 = .{ 0, 0 },
    /// box: half extents; sphere: [radius]; capsule: [radius, half_height].
    dims: [3]f32,
    local_translation: [3]f32,
    local_rotation: [4]f32,
    friction: f32,
    restitution: f32,
    layer_memberships: u32,
    layer_filters: u32,
};

pub const ColliderUpdate = extern struct {
    has_shape: u8,
    /// 0 = box, 1 = sphere, 2 = capsule.
    shape_kind: u8,
    is_sensor: u8,
    reserved: u8 = 0,
    dims: [3]f32,
    local_translation: [3]f32,
    local_rotation: [4]f32,
    friction: f32,
    restitution: f32,
    layer_memberships: u32,
    layer_filters: u32,
};

pub const BodyDesc = extern struct {
    entity: u64,
    pose: Transform,
    /// 0 = dynamic, 1 = static, 2 = kinematic.
    body_type: u8,
    lock_rotation: u8,
    can_sleep: u8,
    start_asleep: u8,
    ccd: u8,
    has_initial_collider: u8,
    lock_axes_mask: u8,
    reserved: u8 = 0,
    mass: f32,
    center_of_mass: [3]f32,
    linear_damping: f32,
    angular_damping: f32,
    gravity_scale: f32,
    initial_collider: ColliderDesc,
};

pub const BodyUpdate = extern struct {
    /// 0 = dynamic, 1 = static, 2 = kinematic.
    body_type: u8,
    can_sleep: u8,
    ccd: u8,
    lock_axes_mask: u8,
    mass: f32,
    center_of_mass: [3]f32,
    linear_damping: f32,
    angular_damping: f32,
    gravity_scale: f32,
};

pub const Velocity = extern struct {
    linear: [3]f32,
    angular: [3]f32,
};

pub const RaycastDesc = extern struct {
    origin: [3]f32,
    direction: [3]f32,
    max_distance: f32,
    exclude_entity: u64,
    has_exclude: u8,
    include_sensors: u8,
    reserved: [2]u8 = .{ 0, 0 },
    layers: u32,
};

pub const RaycastHit = extern struct {
    entity: u64,
    collider_entity: u64 = 0,
    distance: f32,
    point: [3]f32,
    normal: [3]f32,
};

pub const OverlapFilter = extern struct {
    exclude_entity: u64,
    has_exclude: u8,
    include_sensors: u8,
    reserved: [2]u8 = .{ 0, 0 },
    layers: u32,
};

pub const CollisionEvent = extern struct {
    entity_a: u64,
    entity_b: u64,
    collider_entity_a: u64 = 0,
    collider_entity_b: u64 = 0,
    /// 0 = started, 1 = ended.
    phase: u8,
    is_sensor: u8,
    reserved: [2]u8 = .{ 0, 0 },
    normal: [3]f32,
    impulse: f32,
};

/// Backend vtable implemented by a dynamic plugin.
/// `create_body`, `destroy_body`, `set_pose`, `get_pose`, and `step` are mandatory.
pub const Backend = extern struct {
    abi_version: u32 = ABI_VERSION,
    struct_size: u32 = @sizeOf(Backend),
    get_capabilities: ?*const fn (ctx: *anyopaque) callconv(.c) u64 = null,
    create_body: ?*const fn (ctx: *anyopaque, desc: *const BodyDesc, out_id: *u64) callconv(.c) i32 = null,
    destroy_body: ?*const fn (ctx: *anyopaque, body_id: u64) callconv(.c) void = null,
    update_body: ?*const fn (ctx: *anyopaque, body_id: u64, update: *const BodyUpdate) callconv(.c) void = null,
    create_collider: ?*const fn (ctx: *anyopaque, body_id: u64, desc: *const ColliderDesc, out_id: *u64) callconv(.c) i32 = null,
    destroy_collider: ?*const fn (ctx: *anyopaque, collider_id: u64) callconv(.c) void = null,
    update_collider: ?*const fn (ctx: *anyopaque, collider_id: u64, update: *const ColliderUpdate) callconv(.c) void = null,
    set_pose: ?*const fn (ctx: *anyopaque, body_id: u64, xf: *const Transform) callconv(.c) void = null,
    set_kinematic_target: ?*const fn (ctx: *anyopaque, body_id: u64, xf: *const Transform, dt: f32) callconv(.c) void = null,
    get_pose: ?*const fn (ctx: *anyopaque, body_id: u64, out: *Transform) callconv(.c) bool = null,
    set_velocity: ?*const fn (ctx: *anyopaque, body_id: u64, vel: *const Velocity) callconv(.c) void = null,
    get_velocity: ?*const fn (ctx: *anyopaque, body_id: u64, out: *Velocity) callconv(.c) bool = null,
    apply_force: ?*const fn (ctx: *anyopaque, body_id: u64, force: *const [3]f32, torque: *const [3]f32) callconv(.c) void = null,
    apply_impulse: ?*const fn (ctx: *anyopaque, body_id: u64, impulse: *const [3]f32, angular_impulse: *const [3]f32) callconv(.c) void = null,
    step: ?*const fn (ctx: *anyopaque, dt: f32, gravity: *const [3]f32) callconv(.c) i32 = null,
    raycast: ?*const fn (ctx: *anyopaque, desc: *const RaycastDesc, out: *RaycastHit) callconv(.c) bool = null,
    raycast_all: ?*const fn (
        ctx: *anyopaque,
        desc: *const RaycastDesc,
        out_hits: [*]RaycastHit,
        out_cap: usize,
        out_count: *usize,
        out_truncated: *bool,
    ) callconv(.c) i32 = null,
    overlap_sphere: ?*const fn (
        ctx: *anyopaque,
        center: *const [3]f32,
        radius: f32,
        filter: *const OverlapFilter,
        out_entities: [*]u64,
        out_cap: usize,
        out_count: *usize,
        out_truncated: *bool,
    ) callconv(.c) i32 = null,
    drain_events: ?*const fn (ctx: *anyopaque, out_events: [*]CollisionEvent, out_cap: usize) callconv(.c) usize = null,
    clear_events: ?*const fn (ctx: *anyopaque) callconv(.c) usize = null,
};

/// Host-controlled attachment point with exclusive ownership, config, and lifecycle callbacks.
pub const Slot = extern struct {
    abi_version: u32 = ABI_VERSION,
    struct_size: u32 = @sizeOf(Slot),
    owner_id: u64 = 0,
    vtable: ?*const Backend = null,
    ctx: ?*anyopaque = null,
    host_ctx: ?*anyopaque = null,
    attach_fn: ?*const fn (host_ctx: *anyopaque, owner_id: u64, vt: *const Backend, ctx: *anyopaque) callconv(.c) i32 = null,
    detach_fn: ?*const fn (host_ctx: *anyopaque, owner_id: u64) callconv(.c) i32 = null,
    config: Config = .{},
};

/// True when `vt` was built against a compatible ABI and exact struct layout.
pub fn isCompatible(vt: *const Backend) bool {
    return vt.abi_version == ABI_VERSION and vt.struct_size == @sizeOf(Backend);
}

/// True when `vt` implements every mandatory rigid-body lifecycle, pose, and step callback,
/// and all advertised capabilities have matching non-null callbacks (no contact_hooks in C ABI yet).
pub fn hasRequiredOps(vt: *const Backend, ctx: ?*anyopaque) bool {
    const core_ok = vt.create_body != null and
        vt.destroy_body != null and
        vt.set_pose != null and
        vt.get_pose != null and
        vt.step != null;
    if (!core_ok) return false;

    // Inseparable lifecycle and velocity groups.
    if ((vt.create_collider != null) != (vt.destroy_collider != null)) return false;
    if (vt.update_collider != null and vt.create_collider == null) return false;
    if ((vt.set_velocity != null) != (vt.get_velocity != null)) return false;

    if (vt.get_capabilities) |cap_fn| {
        if (ctx) |c| {
            const caps: capabilities.BackendCapabilities = @bitCast(cap_fn(c));
            if (caps.raycast and vt.raycast == null) return false;
            if (caps.overlap and vt.overlap_sphere == null) return false;
            if ((caps.collision_events or caps.sensors) and vt.drain_events == null) return false;
            // C ABI v3 does not marshal contact_hooks across shared-library boundaries yet.
            if (caps.contact_hooks) return false;
        }
    }
    return true;
}

/// Plugin-side check of the slot handed out by the host.
pub fn slotIsCompatible(slot: *const Slot) bool {
    return slot.abi_version == ABI_VERSION and slot.struct_size == @sizeOf(Slot);
}

fn statusToError(rc: i32) capabilities.PhysicsError {
    return switch (rc) {
        ALREADY_ATTACHED => error.BackendAlreadyRegistered,
        INVALID_OWNER => error.InvalidBackendOwner,
        INCOMPLETE_VTABLE => error.IncompleteBackendVTable,
        UNSUPPORTED => error.UnsupportedPhysicsCapability,
        else => error.BackendFailed,
    };
}

/// Exclusively attaches a C-ABI plugin backend to `slot`.
/// Validates ABI compatibility, mandatory vtable callbacks, capability consistency, and ownership.
pub fn attachPlugin(slot: *Slot, owner_id: u64, vt: *const Backend, ctx: *anyopaque) capabilities.PhysicsError!void {
    if (owner_id == 0) return error.InvalidBackendOwner;
    if (!slotIsCompatible(slot) or !isCompatible(vt)) return error.BackendFailed;
    if (!hasRequiredOps(vt, ctx)) return error.IncompleteBackendVTable;
    if (slot.attach_fn) |fn_attach| {
        const hctx = slot.host_ctx orelse return error.BackendFailed;
        const rc = fn_attach(hctx, owner_id, vt, ctx);
        if (rc != OK) return statusToError(rc);
        return;
    }
    if (slot.owner_id != 0 or slot.vtable != null or slot.ctx != null) {
        return error.BackendAlreadyRegistered;
    }
    slot.owner_id = owner_id;
    slot.vtable = vt;
    slot.ctx = ctx;
}

/// Detaches a C-ABI plugin backend only if `owner_id` matches the active owner.
pub fn detachPlugin(slot: *Slot, owner_id: u64) bool {
    if (owner_id == 0 or slot.owner_id != owner_id) return false;
    if (slot.detach_fn) |fn_detach| {
        const hctx = slot.host_ctx orelse return false;
        return fn_detach(hctx, owner_id) == OK;
    }
    slot.vtable = null;
    slot.ctx = null;
    slot.owner_id = 0;
    return true;
}

// ---------------------------------------------------------------------------------------------
// Conversions between Zig contract types and C-ABI extern types.
// ---------------------------------------------------------------------------------------------

pub fn colliderDescToC(c: interface.ColliderDesc) ColliderDesc {
    var d: ColliderDesc = .{
        .entity = @bitCast(c.entity),
        .shape_kind = 0,
        .is_sensor = @intFromBool(c.is_sensor),
        .dims = .{ 0.5, 0.5, 0.5 },
        .local_translation = c.local_translation,
        .local_rotation = c.local_rotation,
        .friction = c.material.friction,
        .restitution = c.material.restitution,
        .layer_memberships = c.layers.memberships,
        .layer_filters = c.layers.filters,
    };
    switch (c.shape) {
        .box => |b| {
            d.shape_kind = 0;
            d.dims = .{ b.half_x, b.half_y, b.half_z };
        },
        .sphere => |s| {
            d.shape_kind = 1;
            d.dims = .{ s.radius, 0, 0 };
        },
        .capsule => |cap| {
            d.shape_kind = 2;
            d.dims = .{ cap.radius, cap.half_height, 0 };
        },
    }
    return d;
}

pub fn colliderDescFromC(d: ColliderDesc) interface.ColliderDesc {
    return .{
        .entity = @bitCast(d.entity),
        .shape = switch (d.shape_kind) {
            0 => .{ .box = .{ .half_x = d.dims[0], .half_y = d.dims[1], .half_z = d.dims[2] } },
            1 => .{ .sphere = .{ .radius = d.dims[0] } },
            else => .{ .capsule = .{ .radius = d.dims[0], .half_height = d.dims[1] } },
        },
        .local_translation = d.local_translation,
        .local_rotation = d.local_rotation,
        .material = .{ .friction = d.friction, .restitution = d.restitution },
        .layers = .{ .memberships = d.layer_memberships, .filters = d.layer_filters },
        .is_sensor = d.is_sensor != 0,
    };
}

pub fn colliderUpdateToC(u: interface.ColliderUpdate) ColliderUpdate {
    var out: ColliderUpdate = .{
        .has_shape = @intFromBool(u.shape != null),
        .shape_kind = 0,
        .is_sensor = @intFromBool(u.is_sensor),
        .dims = .{ 0, 0, 0 },
        .local_translation = u.local_translation,
        .local_rotation = u.local_rotation,
        .friction = u.material.friction,
        .restitution = u.material.restitution,
        .layer_memberships = u.layers.memberships,
        .layer_filters = u.layers.filters,
    };
    if (u.shape) |s| switch (s) {
        .box => |b| {
            out.shape_kind = 0;
            out.dims = .{ b.half_x, b.half_y, b.half_z };
        },
        .sphere => |sp| {
            out.shape_kind = 1;
            out.dims = .{ sp.radius, 0, 0 };
        },
        .capsule => |cap| {
            out.shape_kind = 2;
            out.dims = .{ cap.radius, cap.half_height, 0 };
        },
    };
    return out;
}

pub fn colliderUpdateFromC(u: ColliderUpdate) interface.ColliderUpdate {
    return .{
        .shape = if (u.has_shape != 0) switch (u.shape_kind) {
            0 => .{ .box = .{ .half_x = u.dims[0], .half_y = u.dims[1], .half_z = u.dims[2] } },
            1 => .{ .sphere = .{ .radius = u.dims[0] } },
            else => .{ .capsule = .{ .radius = u.dims[0], .half_height = u.dims[1] } },
        } else null,
        .local_translation = u.local_translation,
        .local_rotation = u.local_rotation,
        .material = .{ .friction = u.friction, .restitution = u.restitution },
        .layers = .{ .memberships = u.layer_memberships, .filters = u.layer_filters },
        .is_sensor = u.is_sensor != 0,
    };
}

fn lockAxesMask(a: components.LockedAxes) u8 {
    var m: u8 = 0;
    if (a.lock_translation_x) m |= 1 << 0;
    if (a.lock_translation_y) m |= 1 << 1;
    if (a.lock_translation_z) m |= 1 << 2;
    if (a.lock_rotation_x) m |= 1 << 3;
    if (a.lock_rotation_y) m |= 1 << 4;
    if (a.lock_rotation_z) m |= 1 << 5;
    return m;
}

fn lockAxesFromMask(m: u8) components.LockedAxes {
    return .{
        .lock_translation_x = (m & (1 << 0)) != 0,
        .lock_translation_y = (m & (1 << 1)) != 0,
        .lock_translation_z = (m & (1 << 2)) != 0,
        .lock_rotation_x = (m & (1 << 3)) != 0,
        .lock_rotation_y = (m & (1 << 4)) != 0,
        .lock_rotation_z = (m & (1 << 5)) != 0,
    };
}

pub fn bodyDescToC(desc: interface.BodyDesc) BodyDesc {
    const empty_col: ColliderDesc = .{
        .shape_kind = 0,
        .is_sensor = 0,
        .dims = .{ 0.5, 0.5, 0.5 },
        .local_translation = .{ 0, 0, 0 },
        .local_rotation = .{ 0, 0, 0, 1 },
        .friction = 0.5,
        .restitution = 0.0,
        .layer_memberships = 0xFFFF_FFFF,
        .layer_filters = 0xFFFF_FFFF,
    };
    return .{
        .entity = @bitCast(desc.entity),
        .pose = .{ .pos = desc.pose.pos, .rot = desc.pose.rot },
        .body_type = switch (desc.body.body_type) {
            .dynamic => 0,
            .static => 1,
            .kinematic => 2,
        },
        .lock_rotation = @intFromBool(desc.body.lock_rotation),
        .can_sleep = @intFromBool(desc.body.can_sleep),
        .start_asleep = @intFromBool(desc.body.start_asleep),
        .ccd = @intFromBool(desc.ccd),
        .has_initial_collider = @intFromBool(desc.initial_collider != null),
        .lock_axes_mask = lockAxesMask(desc.locked_axes),
        .mass = desc.mass_properties.mass,
        .center_of_mass = desc.mass_properties.center_of_mass,
        .linear_damping = desc.body.linear_damping,
        .angular_damping = desc.body.angular_damping,
        .gravity_scale = desc.gravity_scale.scale,
        .initial_collider = if (desc.initial_collider) |ic| colliderDescToC(ic) else empty_col,
    };
}

pub fn bodyDescFromC(d: BodyDesc) interface.BodyDesc {
    return .{
        .entity = @bitCast(d.entity),
        .pose = .{ .pos = d.pose.pos, .rot = d.pose.rot },
        .body = .{
            .body_type = switch (d.body_type) {
                0 => .dynamic,
                1 => .static,
                else => .kinematic,
            },
            .linear_damping = d.linear_damping,
            .angular_damping = d.angular_damping,
            .can_sleep = d.can_sleep != 0,
            .start_asleep = d.start_asleep != 0,
            .lock_rotation = d.lock_rotation != 0,
        },
        .mass_properties = .{
            .mass = d.mass,
            .center_of_mass = d.center_of_mass,
        },
        .gravity_scale = .{ .scale = d.gravity_scale },
        .locked_axes = lockAxesFromMask(d.lock_axes_mask),
        .ccd = d.ccd != 0,
        .initial_collider = if (d.has_initial_collider != 0) colliderDescFromC(d.initial_collider) else null,
    };
}

pub fn bodyUpdateToC(u: interface.BodyUpdate) BodyUpdate {
    return .{
        .body_type = switch (u.body_type) {
            .dynamic => 0,
            .static => 1,
            .kinematic => 2,
        },
        .can_sleep = @intFromBool(u.can_sleep),
        .ccd = @intFromBool(u.ccd),
        .lock_axes_mask = lockAxesMask(u.locked_axes),
        .mass = u.mass_properties.mass,
        .center_of_mass = u.mass_properties.center_of_mass,
        .linear_damping = u.linear_damping,
        .angular_damping = u.angular_damping,
        .gravity_scale = u.gravity_scale,
    };
}

pub fn bodyUpdateFromC(u: BodyUpdate) interface.BodyUpdate {
    return .{
        .body_type = switch (u.body_type) {
            0 => .dynamic,
            1 => .static,
            else => .kinematic,
        },
        .linear_damping = u.linear_damping,
        .angular_damping = u.angular_damping,
        .mass_properties = .{
            .mass = u.mass,
            .center_of_mass = u.center_of_mass,
        },
        .gravity_scale = u.gravity_scale,
        .locked_axes = lockAxesFromMask(u.lock_axes_mask),
        .can_sleep = u.can_sleep != 0,
        .ccd = u.ccd != 0,
    };
}

fn velocityToC(v: components.Velocity) Velocity {
    return .{ .linear = v.linear, .angular = v.angular };
}

fn velocityFromC(v: Velocity) components.Velocity {
    return .{ .linear = v.linear, .angular = v.angular };
}

/// Builds a static C vtable from a Zig backend type `B` (plugin side).
pub fn vtableFor(comptime B: type) *const Backend {
    const Impl = struct {
        fn self(ctx: *anyopaque) *B {
            return @ptrCast(@alignCast(ctx));
        }

        fn getCapabilities(ctx: *anyopaque) callconv(.c) u64 {
            if (@hasDecl(B, "capabilities")) {
                return @bitCast(self(ctx).capabilities());
            }
            return @bitCast(capabilities.BackendCapabilities{ .rigid_bodies = true });
        }

        fn createBody(ctx: *anyopaque, desc: *const BodyDesc, out_id: *u64) callconv(.c) i32 {
            out_id.* = self(ctx).createBody(bodyDescFromC(desc.*)) catch return FAILED;
            return OK;
        }

        fn destroyBody(ctx: *anyopaque, body_id: u64) callconv(.c) void {
            self(ctx).destroyBody(body_id);
        }

        fn updateBody(ctx: *anyopaque, body_id: u64, update: *const BodyUpdate) callconv(.c) void {
            self(ctx).updateBody(body_id, bodyUpdateFromC(update.*));
        }

        fn createCollider(ctx: *anyopaque, body_id: u64, desc: *const ColliderDesc, out_id: *u64) callconv(.c) i32 {
            out_id.* = self(ctx).createCollider(body_id, colliderDescFromC(desc.*)) catch return FAILED;
            return OK;
        }

        fn destroyCollider(ctx: *anyopaque, collider_id: u64) callconv(.c) void {
            self(ctx).destroyCollider(collider_id);
        }

        fn updateCollider(ctx: *anyopaque, collider_id: u64, update: *const ColliderUpdate) callconv(.c) void {
            self(ctx).updateCollider(collider_id, colliderUpdateFromC(update.*));
        }

        fn setPose(ctx: *anyopaque, body_id: u64, xf: *const Transform) callconv(.c) void {
            self(ctx).setPose(body_id, .{ .pos = xf.pos, .rot = xf.rot });
        }

        fn setKinematicTarget(ctx: *anyopaque, body_id: u64, xf: *const Transform, dt: f32) callconv(.c) void {
            self(ctx).setKinematicTarget(body_id, .{ .pos = xf.pos, .rot = xf.rot }, dt);
        }

        fn getPose(ctx: *anyopaque, body_id: u64, out: *Transform) callconv(.c) bool {
            const t = self(ctx).getPose(body_id) orelse return false;
            out.* = .{ .pos = t.pos, .rot = t.rot };
            return true;
        }

        fn setVelocity(ctx: *anyopaque, body_id: u64, vel: *const Velocity) callconv(.c) void {
            self(ctx).setVelocity(body_id, velocityFromC(vel.*));
        }

        fn getVelocity(ctx: *anyopaque, body_id: u64, out: *Velocity) callconv(.c) bool {
            const v = self(ctx).getVelocity(body_id) orelse return false;
            out.* = velocityToC(v);
            return true;
        }

        fn applyForce(ctx: *anyopaque, body_id: u64, force: *const [3]f32, torque: *const [3]f32) callconv(.c) void {
            self(ctx).applyForce(body_id, force.*, torque.*);
        }

        fn applyImpulse(ctx: *anyopaque, body_id: u64, impulse: *const [3]f32, angular_impulse: *const [3]f32) callconv(.c) void {
            self(ctx).applyImpulse(body_id, impulse.*, angular_impulse.*);
        }

        fn step(ctx: *anyopaque, dt: f32, gravity: *const [3]f32) callconv(.c) i32 {
            const res = self(ctx).step(dt, gravity.*);
            if (@typeInfo(@TypeOf(res)) == .error_union) {
                res catch return FAILED;
            }
            return OK;
        }

        fn raycast(ctx: *anyopaque, desc: *const RaycastDesc, out: *RaycastHit) callconv(.c) bool {
            const h = self(ctx).raycast(.{
                .origin = desc.origin,
                .direction = desc.direction,
                .max_distance = desc.max_distance,
                .filter = .{
                    .exclude_entity = if (desc.has_exclude != 0) @bitCast(desc.exclude_entity) else null,
                    .layers = desc.layers,
                    .include_sensors = desc.include_sensors != 0,
                },
            }) orelse return false;
            out.* = .{
                .entity = @bitCast(h.entity),
                .collider_entity = @bitCast(h.collider_entity),
                .distance = h.distance,
                .point = h.point,
                .normal = h.normal,
            };
            return true;
        }

        fn raycastAll(
            ctx: *anyopaque,
            desc: *const RaycastDesc,
            out_hits: [*]RaycastHit,
            out_cap: usize,
            out_count: *usize,
            out_truncated: *bool,
        ) callconv(.c) i32 {
            var stack_buf: [256]queries.RaycastHit = undefined;
            var heap_buf: ?[]queries.RaycastHit = null;
            defer if (heap_buf) |hb| std.heap.page_allocator.free(hb);

            const target_slice: []queries.RaycastHit = if (out_cap <= stack_buf.len)
                stack_buf[0..out_cap]
            else blk: {
                heap_buf = std.heap.page_allocator.alloc(queries.RaycastHit, out_cap) catch return FAILED;
                break :blk heap_buf.?;
            };

            const res = self(ctx).raycastAll(.{
                .origin = desc.origin,
                .direction = desc.direction,
                .max_distance = desc.max_distance,
                .filter = .{
                    .exclude_entity = if (desc.has_exclude != 0) @bitCast(desc.exclude_entity) else null,
                    .layers = desc.layers,
                    .include_sensors = desc.include_sensors != 0,
                },
            }, target_slice);
            const written = @min(res.count, out_cap);
            for (0..written) |i| {
                out_hits[i] = .{
                    .entity = @bitCast(target_slice[i].entity),
                    .collider_entity = @bitCast(target_slice[i].collider_entity),
                    .distance = target_slice[i].distance,
                    .point = target_slice[i].point,
                    .normal = target_slice[i].normal,
                };
            }
            out_count.* = written;
            out_truncated.* = res.truncated;
            return OK;
        }

        fn overlapSphere(
            ctx: *anyopaque,
            center: *const [3]f32,
            radius: f32,
            filter: *const OverlapFilter,
            out_entities: [*]u64,
            out_cap: usize,
            out_count: *usize,
            out_truncated: *bool,
        ) callconv(.c) i32 {
            var stack_buf: [256]engine.EntityHandle = undefined;
            var heap_buf: ?[]engine.EntityHandle = null;
            defer if (heap_buf) |hb| std.heap.page_allocator.free(hb);

            const target_slice: []engine.EntityHandle = if (out_cap <= stack_buf.len)
                stack_buf[0..out_cap]
            else blk: {
                heap_buf = std.heap.page_allocator.alloc(engine.EntityHandle, out_cap) catch return FAILED;
                break :blk heap_buf.?;
            };

            const res = self(ctx).overlapSphere(center.*, radius, .{
                .exclude_entity = if (filter.has_exclude != 0) @bitCast(filter.exclude_entity) else null,
                .layers = filter.layers,
                .include_sensors = filter.include_sensors != 0,
            }, target_slice);
            const written = @min(res.count, out_cap);
            for (0..written) |i| out_entities[i] = @bitCast(target_slice[i]);
            out_count.* = written;
            out_truncated.* = res.truncated;
            return OK;
        }

        fn drainEvents(ctx: *anyopaque, out_events: [*]CollisionEvent, out_cap: usize) callconv(.c) usize {
            var stack_buf: [256]events.CollisionEvent = undefined;
            var heap_buf: ?[]events.CollisionEvent = null;
            defer if (heap_buf) |hb| std.heap.page_allocator.free(hb);

            const target_slice: []events.CollisionEvent = if (out_cap <= stack_buf.len)
                stack_buf[0..out_cap]
            else blk: {
                heap_buf = std.heap.page_allocator.alloc(events.CollisionEvent, out_cap) catch return 0;
                break :blk heap_buf.?;
            };

            const n = @min(self(ctx).drainEvents(target_slice), out_cap);
            for (0..n) |i| {
                out_events[i] = .{
                    .entity_a = @bitCast(target_slice[i].entity_a),
                    .entity_b = @bitCast(target_slice[i].entity_b),
                    .collider_entity_a = @bitCast(target_slice[i].collider_entity_a),
                    .collider_entity_b = @bitCast(target_slice[i].collider_entity_b),
                    .phase = @intFromEnum(target_slice[i].phase),
                    .is_sensor = @intFromBool(target_slice[i].is_sensor),
                    .normal = target_slice[i].normal,
                    .impulse = target_slice[i].impulse,
                };
            }
            return n;
        }

        fn clearEvents(ctx: *anyopaque) callconv(.c) usize {
            return self(ctx).clearEvents();
        }
    };

    return &.{
        .abi_version = ABI_VERSION,
        .struct_size = @sizeOf(Backend),
        .get_capabilities = Impl.getCapabilities,
        .create_body = if (@hasDecl(B, "createBody")) Impl.createBody else null,
        .destroy_body = if (@hasDecl(B, "destroyBody")) Impl.destroyBody else null,
        .update_body = if (@hasDecl(B, "updateBody")) Impl.updateBody else null,
        .create_collider = if (@hasDecl(B, "createCollider")) Impl.createCollider else null,
        .destroy_collider = if (@hasDecl(B, "destroyCollider")) Impl.destroyCollider else null,
        .update_collider = if (@hasDecl(B, "updateCollider")) Impl.updateCollider else null,
        .set_pose = if (@hasDecl(B, "setPose")) Impl.setPose else null,
        .set_kinematic_target = if (@hasDecl(B, "setKinematicTarget")) Impl.setKinematicTarget else null,
        .get_pose = if (@hasDecl(B, "getPose")) Impl.getPose else null,
        .set_velocity = if (@hasDecl(B, "setVelocity")) Impl.setVelocity else null,
        .get_velocity = if (@hasDecl(B, "getVelocity")) Impl.getVelocity else null,
        .apply_force = if (@hasDecl(B, "applyForce")) Impl.applyForce else null,
        .apply_impulse = if (@hasDecl(B, "applyImpulse")) Impl.applyImpulse else null,
        .step = if (@hasDecl(B, "step")) Impl.step else null,
        .raycast = if (@hasDecl(B, "raycast")) Impl.raycast else null,
        .raycast_all = if (@hasDecl(B, "raycastAll")) Impl.raycastAll else null,
        .overlap_sphere = if (@hasDecl(B, "overlapSphere")) Impl.overlapSphere else null,
        .drain_events = if (@hasDecl(B, "drainEvents")) Impl.drainEvents else null,
        .clear_events = if (@hasDecl(B, "clearEvents")) Impl.clearEvents else null,
    };
}

// ---------------------------------------------------------------------------------------------
// Host-side dispatch helpers used by PhysicsService when `slot` is populated.
// ---------------------------------------------------------------------------------------------

fn checkedSlot(slot: *const Slot) ?struct { vt: *const Backend, ctx: *anyopaque } {
    const vt = slot.vtable orelse return null;
    const ctx = slot.ctx orelse return null;
    if (!isCompatible(vt)) return null;
    return .{ .vt = vt, .ctx = ctx };
}

pub fn hostCapabilities(slot: *const Slot) capabilities.BackendCapabilities {
    const s = checkedSlot(slot) orelse return .{};
    const f = s.vt.get_capabilities orelse return .{ .rigid_bodies = true };
    return @bitCast(f(s.ctx));
}

pub fn hostCreateBody(slot: *const Slot, desc: interface.BodyDesc) capabilities.PhysicsError!u64 {
    const s = checkedSlot(slot) orelse return error.MissingPhysicsBackend;
    const f = s.vt.create_body orelse return error.UnsupportedPhysicsCapability;
    const c_desc = bodyDescToC(desc);
    var id: u64 = 0;
    if (f(s.ctx, &c_desc, &id) != OK) return error.BackendFailed;
    return id;
}

pub fn hostDestroyBody(slot: *const Slot, body_id: u64) void {
    const s = checkedSlot(slot) orelse return;
    if (s.vt.destroy_body) |f| f(s.ctx, body_id);
}

pub fn hostUpdateBody(slot: *const Slot, body_id: u64, update: interface.BodyUpdate) capabilities.PhysicsError!void {
    const s = checkedSlot(slot) orelse return error.MissingPhysicsBackend;
    const f = s.vt.update_body orelse return error.UnsupportedPhysicsCapability;
    const c_up = bodyUpdateToC(update);
    f(s.ctx, body_id, &c_up);
}

pub fn hostCreateCollider(slot: *const Slot, body_id: u64, desc: interface.ColliderDesc) capabilities.PhysicsError!u64 {
    const s = checkedSlot(slot) orelse return error.MissingPhysicsBackend;
    const f = s.vt.create_collider orelse return error.UnsupportedPhysicsCapability;
    const c_desc = colliderDescToC(desc);
    var id: u64 = 0;
    if (f(s.ctx, body_id, &c_desc, &id) != OK) return error.BackendFailed;
    return id;
}

pub fn hostDestroyCollider(slot: *const Slot, collider_id: u64) void {
    const s = checkedSlot(slot) orelse return;
    if (s.vt.destroy_collider) |f| f(s.ctx, collider_id);
}

pub fn hostUpdateCollider(slot: *const Slot, collider_id: u64, update: interface.ColliderUpdate) capabilities.PhysicsError!void {
    const s = checkedSlot(slot) orelse return error.MissingPhysicsBackend;
    const f = s.vt.update_collider orelse return error.UnsupportedPhysicsCapability;
    const c_up = colliderUpdateToC(update);
    f(s.ctx, collider_id, &c_up);
}

pub fn hostSetPose(slot: *const Slot, body_id: u64, pose: interface.BodyPose) void {
    const s = checkedSlot(slot) orelse return;
    if (s.vt.set_pose) |f| {
        const xf: Transform = .{ .pos = pose.pos, .rot = pose.rot };
        f(s.ctx, body_id, &xf);
    }
}

pub fn hostSetKinematicTarget(slot: *const Slot, body_id: u64, pose: interface.BodyPose, dt: f32) void {
    const s = checkedSlot(slot) orelse return;
    const xf: Transform = .{ .pos = pose.pos, .rot = pose.rot };
    if (s.vt.set_kinematic_target) |f| {
        f(s.ctx, body_id, &xf, dt);
    } else if (s.vt.set_pose) |f| {
        f(s.ctx, body_id, &xf);
    }
}

pub fn hostGetPose(slot: *const Slot, body_id: u64) ?interface.BodyPose {
    const s = checkedSlot(slot) orelse return null;
    const f = s.vt.get_pose orelse return null;
    var out: Transform = undefined;
    if (!f(s.ctx, body_id, &out)) return null;
    return .{ .pos = out.pos, .rot = out.rot };
}

pub fn hostSetVelocity(slot: *const Slot, body_id: u64, vel: components.Velocity) capabilities.PhysicsError!void {
    const s = checkedSlot(slot) orelse return error.MissingPhysicsBackend;
    const f = s.vt.set_velocity orelse return error.UnsupportedPhysicsCapability;
    const v = velocityToC(vel);
    f(s.ctx, body_id, &v);
}

pub fn hostGetVelocity(slot: *const Slot, body_id: u64) ?components.Velocity {
    const s = checkedSlot(slot) orelse return null;
    const f = s.vt.get_velocity orelse return null;
    var out: Velocity = undefined;
    if (!f(s.ctx, body_id, &out)) return null;
    return velocityFromC(out);
}

pub fn hostApplyForce(slot: *const Slot, body_id: u64, force: [3]f32, torque: [3]f32) capabilities.PhysicsError!void {
    const s = checkedSlot(slot) orelse return error.MissingPhysicsBackend;
    const f = s.vt.apply_force orelse return error.UnsupportedPhysicsCapability;
    f(s.ctx, body_id, &force, &torque);
}

pub fn hostApplyImpulse(slot: *const Slot, body_id: u64, impulse: [3]f32, angular_impulse: [3]f32) capabilities.PhysicsError!void {
    const s = checkedSlot(slot) orelse return error.MissingPhysicsBackend;
    const f = s.vt.apply_impulse orelse return error.UnsupportedPhysicsCapability;
    f(s.ctx, body_id, &impulse, &angular_impulse);
}

pub fn hostStep(slot: *const Slot, dt: f32, gravity: [3]f32) !void {
    const s = checkedSlot(slot) orelse return error.MissingPhysicsBackend;
    const f = s.vt.step orelse return error.IncompleteBackendVTable;
    if (f(s.ctx, dt, &gravity) != OK) return error.BackendFailed;
}

pub fn hostRaycast(slot: *const Slot, desc: queries.RaycastDesc) capabilities.PhysicsError!?queries.RaycastHit {
    const s = checkedSlot(slot) orelse return error.MissingPhysicsBackend;
    const f = s.vt.raycast orelse return error.UnsupportedPhysicsCapability;
    const c_desc: RaycastDesc = .{
        .origin = desc.origin,
        .direction = desc.direction,
        .max_distance = desc.max_distance,
        .exclude_entity = if (desc.filter.exclude_entity) |e| @bitCast(e) else 0,
        .has_exclude = @intFromBool(desc.filter.exclude_entity != null),
        .include_sensors = @intFromBool(desc.filter.include_sensors),
        .layers = desc.filter.layers,
    };
    var out: RaycastHit = undefined;
    if (!f(s.ctx, &c_desc, &out)) return null;
    return .{
        .entity = @bitCast(out.entity),
        .collider_entity = @bitCast(out.collider_entity),
        .distance = out.distance,
        .point = out.point,
        .normal = out.normal,
    };
}

pub fn hostRaycastAll(
    slot: *const Slot,
    desc: queries.RaycastDesc,
    out_hits: []queries.RaycastHit,
) capabilities.PhysicsError!queries.RaycastAllResult {
    const s = checkedSlot(slot) orelse return error.MissingPhysicsBackend;
    const f = s.vt.raycast_all orelse return error.UnsupportedPhysicsCapability;
    const c_desc: RaycastDesc = .{
        .origin = desc.origin,
        .direction = desc.direction,
        .max_distance = desc.max_distance,
        .exclude_entity = if (desc.filter.exclude_entity) |e| @bitCast(e) else 0,
        .has_exclude = @intFromBool(desc.filter.exclude_entity != null),
        .include_sensors = @intFromBool(desc.filter.include_sensors),
        .layers = desc.filter.layers,
    };
    var stack_buf: [256]RaycastHit = undefined;
    var heap_buf: ?[]RaycastHit = null;
    defer if (heap_buf) |hb| std.heap.page_allocator.free(hb);

    const c_slice: []RaycastHit = if (out_hits.len <= stack_buf.len)
        stack_buf[0..out_hits.len]
    else blk: {
        heap_buf = std.heap.page_allocator.alloc(RaycastHit, out_hits.len) catch return error.BackendFailed;
        break :blk heap_buf.?;
    };

    var count: usize = 0;
    var truncated: bool = false;
    if (f(s.ctx, &c_desc, c_slice.ptr, c_slice.len, &count, &truncated) != OK) return error.BackendFailed;
    const safe_count = @min(count, out_hits.len);
    for (0..safe_count) |i| {
        out_hits[i] = .{
            .entity = @bitCast(c_slice[i].entity),
            .collider_entity = @bitCast(c_slice[i].collider_entity),
            .distance = c_slice[i].distance,
            .point = c_slice[i].point,
            .normal = c_slice[i].normal,
        };
    }
    return .{ .count = safe_count, .truncated = truncated };
}

pub fn hostOverlapSphere(
    slot: *const Slot,
    center: [3]f32,
    radius: f32,
    filter: queries.QueryFilter,
    out_entities: []engine.EntityHandle,
) capabilities.PhysicsError!queries.OverlapResult {
    const s = checkedSlot(slot) orelse return error.MissingPhysicsBackend;
    const f = s.vt.overlap_sphere orelse return error.UnsupportedPhysicsCapability;
    const c_filter: OverlapFilter = .{
        .exclude_entity = if (filter.exclude_entity) |e| @bitCast(e) else 0,
        .has_exclude = @intFromBool(filter.exclude_entity != null),
        .include_sensors = @intFromBool(filter.include_sensors),
        .layers = filter.layers,
    };
    var stack_buf: [256]u64 = undefined;
    var heap_buf: ?[]u64 = null;
    defer if (heap_buf) |hb| std.heap.page_allocator.free(hb);

    const c_slice: []u64 = if (out_entities.len <= stack_buf.len)
        stack_buf[0..out_entities.len]
    else blk: {
        heap_buf = std.heap.page_allocator.alloc(u64, out_entities.len) catch return error.BackendFailed;
        break :blk heap_buf.?;
    };

    var count: usize = 0;
    var truncated: bool = false;
    if (f(s.ctx, &center, radius, &c_filter, c_slice.ptr, c_slice.len, &count, &truncated) != OK) return error.BackendFailed;
    const safe_count = @min(count, out_entities.len);
    for (0..safe_count) |i| out_entities[i] = @bitCast(c_slice[i]);
    return .{ .count = safe_count, .truncated = truncated };
}

pub fn hostDrainEvents(slot: *const Slot, out_events: []events.CollisionEvent) usize {
    const s = checkedSlot(slot) orelse return 0;
    const f = s.vt.drain_events orelse return 0;
    var stack_buf: [256]CollisionEvent = undefined;
    var heap_buf: ?[]CollisionEvent = null;
    defer if (heap_buf) |hb| std.heap.page_allocator.free(hb);

    const c_slice: []CollisionEvent = if (out_events.len <= stack_buf.len)
        stack_buf[0..out_events.len]
    else blk: {
        heap_buf = std.heap.page_allocator.alloc(CollisionEvent, out_events.len) catch return 0;
        break :blk heap_buf.?;
    };

    const n = @min(f(s.ctx, c_slice.ptr, c_slice.len), out_events.len);
    for (0..n) |i| {
        out_events[i] = .{
            .entity_a = @bitCast(c_slice[i].entity_a),
            .entity_b = @bitCast(c_slice[i].entity_b),
            .collider_entity_a = @bitCast(c_slice[i].collider_entity_a),
            .collider_entity_b = @bitCast(c_slice[i].collider_entity_b),
            .phase = if (c_slice[i].phase == 0) .started else .ended,
            .normal = c_slice[i].normal,
            .impulse = c_slice[i].impulse,
            .is_sensor = c_slice[i].is_sensor != 0,
        };
    }
    return n;
}

pub fn hostClearEvents(slot: *const Slot) ?usize {
    const s = checkedSlot(slot) orelse return null;
    const f = s.vt.clear_events orelse return null;
    return f(s.ctx);
}
