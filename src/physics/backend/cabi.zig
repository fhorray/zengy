//! Stable C ABI between the engine and dynamically loaded physics backend plugins.
//!
//! Everything crossing a shared-library boundary uses `extern` types and explicit status codes.
//! Handshake: the host registers `engine.physics.backend` v2 whose API is a `Slot`.
//! A plugin validates `abi_version` / `struct_size` and calls `attachPlugin` with a non-zero
//! `owner_id` so two plugins cannot silently overwrite each other and unloading one plugin
//! cannot detach another plugin's backend.

const std = @import("std");
const engine = @import("engine");
const capabilities = @import("../capabilities.zig");
const components = @import("../components.zig");
const queries = @import("../queries/queries.zig");
const interface = @import("interface.zig");

/// Bump when any extern type below changes layout or semantics.
pub const ABI_VERSION: u32 = 2;

/// Capability the host registers (major version 2) and plugins request.
pub const CAPABILITY = "engine.physics.backend";

/// Explicit status codes returned by C-ABI backend callbacks and attachment helpers.
pub const Status = enum(i32) {
    ok = 0,
    failed = 1,
    unsupported = 2,
    invalid_handle = 3,
    already_attached = 4,
    invalid_owner = 5,
    _,
};

pub const OK: i32 = @intFromEnum(Status.ok);
pub const FAILED: i32 = @intFromEnum(Status.failed);
pub const UNSUPPORTED: i32 = @intFromEnum(Status.unsupported);
pub const INVALID_HANDLE: i32 = @intFromEnum(Status.invalid_handle);
pub const ALREADY_ATTACHED: i32 = @intFromEnum(Status.already_attached);
pub const INVALID_OWNER: i32 = @intFromEnum(Status.invalid_owner);

pub const Transform = extern struct {
    pos: [3]f32,
    /// Unit quaternion `(x, y, z, w)`.
    rot: [4]f32,
};

pub const ColliderDesc = extern struct {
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
    distance: f32,
    point: [3]f32,
    normal: [3]f32,
};

/// Backend vtable implemented by a dynamic plugin.
pub const Backend = extern struct {
    abi_version: u32 = ABI_VERSION,
    struct_size: u32 = @sizeOf(Backend),
    get_capabilities: ?*const fn (ctx: *anyopaque) callconv(.c) u64 = null,
    create_body: ?*const fn (ctx: *anyopaque, desc: *const BodyDesc, out_id: *u64) callconv(.c) i32 = null,
    destroy_body: ?*const fn (ctx: *anyopaque, body_id: u64) callconv(.c) void = null,
    create_collider: ?*const fn (ctx: *anyopaque, body_id: u64, desc: *const ColliderDesc, out_id: *u64) callconv(.c) i32 = null,
    destroy_collider: ?*const fn (ctx: *anyopaque, collider_id: u64) callconv(.c) void = null,
    set_pose: ?*const fn (ctx: *anyopaque, body_id: u64, xf: *const Transform) callconv(.c) void = null,
    get_pose: ?*const fn (ctx: *anyopaque, body_id: u64, out: *Transform) callconv(.c) bool = null,
    set_velocity: ?*const fn (ctx: *anyopaque, body_id: u64, vel: *const Velocity) callconv(.c) void = null,
    get_velocity: ?*const fn (ctx: *anyopaque, body_id: u64, out: *Velocity) callconv(.c) bool = null,
    apply_force: ?*const fn (ctx: *anyopaque, body_id: u64, force: *const [3]f32, torque: *const [3]f32) callconv(.c) void = null,
    apply_impulse: ?*const fn (ctx: *anyopaque, body_id: u64, impulse: *const [3]f32, angular_impulse: *const [3]f32) callconv(.c) void = null,
    step: ?*const fn (ctx: *anyopaque, dt: f32, gravity: *const [3]f32) callconv(.c) i32 = null,
    raycast: ?*const fn (ctx: *anyopaque, desc: *const RaycastDesc, out: *RaycastHit) callconv(.c) bool = null,
};

/// Host-owned attachment point with explicit exclusive ownership tracking.
pub const Slot = extern struct {
    abi_version: u32 = ABI_VERSION,
    struct_size: u32 = @sizeOf(Slot),
    owner_id: u64 = 0,
    vtable: ?*const Backend = null,
    ctx: ?*anyopaque = null,
};

/// True when `vt` was built against a compatible ABI.
pub fn isCompatible(vt: *const Backend) bool {
    return vt.abi_version == ABI_VERSION and vt.struct_size >= @sizeOf(Backend);
}

/// Plugin-side check of the slot handed out by the host.
pub fn slotIsCompatible(slot: *const Slot) bool {
    return slot.abi_version == ABI_VERSION and slot.struct_size == @sizeOf(Slot);
}

/// Exclusively attaches a C-ABI plugin backend to `slot`.
/// Fails with `error.BackendAlreadyRegistered` if another backend is already active.
pub fn attachPlugin(slot: *Slot, owner_id: u64, vt: *const Backend, ctx: *anyopaque) capabilities.PhysicsError!void {
    if (owner_id == 0) return error.InvalidBackendOwner;
    if (!slotIsCompatible(slot) or !isCompatible(vt)) return error.BackendFailed;
    if (slot.owner_id != 0 or slot.vtable != null or slot.ctx != null) {
        return error.BackendAlreadyRegistered;
    }
    slot.owner_id = owner_id;
    slot.vtable = vt;
    slot.ctx = ctx;
}

/// Detaches a C-ABI plugin backend only if `owner_id` matches the active owner.
/// Returns true if detached, false if `slot` was owned by someone else or empty.
pub fn detachPlugin(slot: *Slot, owner_id: u64) bool {
    if (owner_id == 0 or slot.owner_id != owner_id) return false;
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

        fn createCollider(ctx: *anyopaque, body_id: u64, desc: *const ColliderDesc, out_id: *u64) callconv(.c) i32 {
            out_id.* = self(ctx).createCollider(body_id, colliderDescFromC(desc.*)) catch return FAILED;
            return OK;
        }

        fn destroyCollider(ctx: *anyopaque, collider_id: u64) callconv(.c) void {
            self(ctx).destroyCollider(collider_id);
        }

        fn setPose(ctx: *anyopaque, body_id: u64, xf: *const Transform) callconv(.c) void {
            self(ctx).setPose(body_id, .{ .pos = xf.pos, .rot = xf.rot });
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
                .distance = h.distance,
                .point = h.point,
                .normal = h.normal,
            };
            return true;
        }
    };

    return &.{
        .abi_version = ABI_VERSION,
        .struct_size = @sizeOf(Backend),
        .get_capabilities = Impl.getCapabilities,
        .create_body = if (@hasDecl(B, "createBody")) Impl.createBody else null,
        .destroy_body = if (@hasDecl(B, "destroyBody")) Impl.destroyBody else null,
        .create_collider = if (@hasDecl(B, "createCollider")) Impl.createCollider else null,
        .destroy_collider = if (@hasDecl(B, "destroyCollider")) Impl.destroyCollider else null,
        .set_pose = if (@hasDecl(B, "setPose")) Impl.setPose else null,
        .get_pose = if (@hasDecl(B, "getPose")) Impl.getPose else null,
        .set_velocity = if (@hasDecl(B, "setVelocity")) Impl.setVelocity else null,
        .get_velocity = if (@hasDecl(B, "getVelocity")) Impl.getVelocity else null,
        .apply_force = if (@hasDecl(B, "applyForce")) Impl.applyForce else null,
        .apply_impulse = if (@hasDecl(B, "applyImpulse")) Impl.applyImpulse else null,
        .step = if (@hasDecl(B, "step")) Impl.step else null,
        .raycast = if (@hasDecl(B, "raycast")) Impl.raycast else null,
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

pub fn hostCreateBody(slot: *const Slot, desc: interface.BodyDesc) !u64 {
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

pub fn hostCreateCollider(slot: *const Slot, body_id: u64, desc: interface.ColliderDesc) !u64 {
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

pub fn hostSetPose(slot: *const Slot, body_id: u64, pose: interface.BodyPose) void {
    const s = checkedSlot(slot) orelse return;
    if (s.vt.set_pose) |f| {
        const xf: Transform = .{ .pos = pose.pos, .rot = pose.rot };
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

pub fn hostSetVelocity(slot: *const Slot, body_id: u64, vel: components.Velocity) void {
    const s = checkedSlot(slot) orelse return;
    if (s.vt.set_velocity) |f| {
        const v = velocityToC(vel);
        f(s.ctx, body_id, &v);
    }
}

pub fn hostGetVelocity(slot: *const Slot, body_id: u64) ?components.Velocity {
    const s = checkedSlot(slot) orelse return null;
    const f = s.vt.get_velocity orelse return null;
    var out: Velocity = undefined;
    if (!f(s.ctx, body_id, &out)) return null;
    return velocityFromC(out);
}

pub fn hostApplyForce(slot: *const Slot, body_id: u64, force: [3]f32, torque: [3]f32) void {
    const s = checkedSlot(slot) orelse return;
    if (s.vt.apply_force) |f| f(s.ctx, body_id, &force, &torque);
}

pub fn hostApplyImpulse(slot: *const Slot, body_id: u64, impulse: [3]f32, angular_impulse: [3]f32) void {
    const s = checkedSlot(slot) orelse return;
    if (s.vt.apply_impulse) |f| f(s.ctx, body_id, &impulse, &angular_impulse);
}

pub fn hostStep(slot: *const Slot, dt: f32, gravity: [3]f32) !void {
    const s = checkedSlot(slot) orelse return;
    const f = s.vt.step orelse return;
    if (f(s.ctx, dt, &gravity) != OK) return error.BackendFailed;
}

pub fn hostRaycast(slot: *const Slot, desc: queries.RaycastDesc) !?queries.RaycastHit {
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
        .distance = out.distance,
        .point = out.point,
        .normal = out.normal,
    };
}
