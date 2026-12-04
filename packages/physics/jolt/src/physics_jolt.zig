//! Optional Jolt Physics Backend Package (`official.physics.jolt`).
//!
//! Implements `physics.PhysicsBackendVTable` backed by JoltPhysics (C++17)
//! via `jolt_c_api.h` and attaches exclusively to `physics.PhysicsService`.

const std = @import("std");
const engine = @import("engine");
const physics = @import("physics");

const c = struct {
    pub const JoltWorld = opaque {};
    pub extern "c" fn jolt_world_create() ?*JoltWorld;
    pub extern "c" fn jolt_world_create_ex(
        max_bodies: u32,
        max_body_pairs: u32,
        max_contact_constraints: u32,
        worker_threads: u32,
        temp_memory_bytes: usize,
    ) ?*JoltWorld;
    pub extern "c" fn jolt_world_destroy(world: *JoltWorld) void;
    pub extern "c" fn jolt_world_create_body(
        world: *JoltWorld,
        entity_u64: u64,
        pos: *const [3]f32,
        rot_quat: *const [4]f32,
        body_type: u8,
        mass: f32,
        linear_damping: f32,
        angular_damping: f32,
        gravity_scale: f32,
        lock_axes_mask: u8,
        lock_rotation: bool,
        can_sleep: bool,
        ccd: bool,
        shape_kind: u8,
        dim0: f32,
        dim1: f32,
        dim2: f32,
        local_pos: *const [3]f32,
        local_rot: *const [4]f32,
        friction: f32,
        restitution: f32,
        is_sensor: bool,
        layer_memberships: u32,
        layer_filters: u32,
    ) u64;
    pub extern "c" fn jolt_world_destroy_body(world: *JoltWorld, body_handle: u64) void;
    pub extern "c" fn jolt_world_update_body(
        world: *JoltWorld,
        body_handle: u64,
        body_type: u8,
        mass: f32,
        linear_damping: f32,
        angular_damping: f32,
        gravity_scale: f32,
        lock_axes_mask: u8,
        can_sleep: bool,
        ccd: bool,
    ) void;
    pub extern "c" fn jolt_world_set_transform(world: *JoltWorld, body_handle: u64, pos: *const [3]f32, rot_quat: *const [4]f32) void;
    pub extern "c" fn jolt_world_move_kinematic(world: *JoltWorld, body_handle: u64, pos: *const [3]f32, rot_quat: *const [4]f32, dt: f32) void;
    pub extern "c" fn jolt_world_get_transform(world: *JoltWorld, body_handle: u64, out_pos: *[3]f32, out_quat: *[4]f32) bool;
    pub extern "c" fn jolt_world_set_velocity(world: *JoltWorld, body_handle: u64, vel: *const [3]f32, ang_vel: *const [3]f32) void;
    pub extern "c" fn jolt_world_get_velocity(world: *JoltWorld, body_handle: u64, out_vel: *[3]f32, out_ang_vel: *[3]f32) bool;
    pub extern "c" fn jolt_world_apply_force(world: *JoltWorld, body_handle: u64, force: *const [3]f32, torque: *const [3]f32) void;
    pub extern "c" fn jolt_world_apply_impulse(world: *JoltWorld, body_handle: u64, impulse: *const [3]f32, angular_impulse: *const [3]f32) void;
    pub extern "c" fn jolt_world_step(world: *JoltWorld, dt: f32, gravity: *const [3]f32) bool;
    pub extern "c" fn jolt_world_raycast(
        world: *JoltWorld,
        origin: *const [3]f32,
        dir: *const [3]f32,
        max_distance: f32,
        exclude_entity_u64: u64,
        has_exclude: bool,
        include_sensors: bool,
        layer_mask: u32,
        out_entity_u64: *u64,
        out_distance: *f32,
        out_point: *[3]f32,
        out_normal: *[3]f32,
    ) bool;
};

pub const MODULE_OWNER_ID: u64 = 2013;

fn lockAxesMask(a: physics.LockedAxes) u8 {
    var m: u8 = 0;
    if (a.lock_translation_x) m |= 1 << 0;
    if (a.lock_translation_y) m |= 1 << 1;
    if (a.lock_translation_z) m |= 1 << 2;
    if (a.lock_rotation_x) m |= 1 << 3;
    if (a.lock_rotation_y) m |= 1 << 4;
    if (a.lock_rotation_z) m |= 1 << 5;
    return m;
}

pub const JoltBackend = struct {
    world: *c.JoltWorld,

    pub fn init() !JoltBackend {
        return initWithConfig(.{});
    }

    pub fn initWithConfig(cfg: physics.PhysicsConfig) !JoltBackend {
        const w = c.jolt_world_create_ex(
            cfg.max_bodies,
            cfg.max_body_pairs,
            cfg.max_contact_constraints,
            cfg.worker_threads orelse 0,
            cfg.temporary_memory_bytes,
        ) orelse return error.JoltInitFailed;
        return .{ .world = w };
    }

    pub fn deinit(self: *JoltBackend) void {
        c.jolt_world_destroy(self.world);
    }

    pub fn vtable() *const physics.PhysicsBackendVTable {
        return &backend_vtable;
    }

    pub fn attachTo(self: *JoltBackend, svc: *physics.PhysicsService) !void {
        try svc.registerBackend(MODULE_OWNER_ID, &backend_vtable, self);
    }

    pub fn capabilities(_: *const JoltBackend) physics.BackendCapabilities {
        return .{
            .rigid_bodies = true,
            .sensors = false,
            .raycast = true,
        };
    }

    pub fn createBody(self: *JoltBackend, desc: physics.BodyDesc) !u64 {
        const col = desc.initial_collider orelse return error.UnsupportedPhysicsCapability;

        const body_type: u8 = switch (desc.body.body_type) {
            .dynamic => 0,
            .static => 1,
            .kinematic => 2,
        };

        var shape_kind: u8 = 0;
        var dim0: f32 = 0.5;
        var dim1: f32 = 0.5;
        var dim2: f32 = 0.5;
        switch (col.shape) {
            .box => |b| {
                shape_kind = 0;
                dim0 = b.half_x;
                dim1 = b.half_y;
                dim2 = b.half_z;
            },
            .sphere => |s| {
                shape_kind = 1;
                dim0 = s.radius;
            },
            .capsule => |cap| {
                shape_kind = 2;
                dim0 = cap.radius;
                dim1 = cap.half_height;
            },
        }

        const entity_u64: u64 = @bitCast(desc.entity);
        const handle = c.jolt_world_create_body(
            self.world,
            entity_u64,
            &desc.pose.pos,
            &desc.pose.rot,
            body_type,
            desc.mass_properties.mass,
            desc.body.linear_damping,
            desc.body.angular_damping,
            desc.gravity_scale.scale,
            lockAxesMask(desc.locked_axes),
            desc.body.lock_rotation,
            desc.body.can_sleep,
            desc.ccd,
            shape_kind,
            dim0,
            dim1,
            dim2,
            &col.local_translation,
            &col.local_rotation,
            col.material.friction,
            col.material.restitution,
            col.is_sensor,
            col.layers.memberships,
            col.layers.filters,
        );
        if (handle == 0) return error.CreateBodyFailed;
        return handle;
    }

    pub fn destroyBody(self: *JoltBackend, body_id: u64) void {
        c.jolt_world_destroy_body(self.world, body_id);
    }

    pub fn updateBody(self: *JoltBackend, body_id: u64, update: physics.BodyUpdate) void {
        const body_type: u8 = switch (update.body_type) {
            .dynamic => 0,
            .static => 1,
            .kinematic => 2,
        };
        c.jolt_world_update_body(
            self.world,
            body_id,
            body_type,
            update.mass_properties.mass,
            update.linear_damping,
            update.angular_damping,
            update.gravity_scale,
            lockAxesMask(update.locked_axes),
            update.can_sleep,
            update.ccd,
        );
    }

    pub fn setPose(self: *JoltBackend, body_id: u64, pose: physics.BodyPose) void {
        c.jolt_world_set_transform(self.world, body_id, &pose.pos, &pose.rot);
    }

    pub fn setKinematicTarget(self: *JoltBackend, body_id: u64, pose: physics.BodyPose, dt: f32) void {
        c.jolt_world_move_kinematic(self.world, body_id, &pose.pos, &pose.rot, dt);
    }

    pub fn getPose(self: *const JoltBackend, body_id: u64) ?physics.BodyPose {
        var pos: [3]f32 = .{ 0, 0, 0 };
        var rot: [4]f32 = .{ 0, 0, 0, 1 };
        if (!c.jolt_world_get_transform(self.world, body_id, &pos, &rot)) return null;
        return .{ .pos = pos, .rot = rot };
    }

    pub fn setVelocity(self: *JoltBackend, body_id: u64, vel: physics.Velocity) void {
        c.jolt_world_set_velocity(self.world, body_id, &vel.linear, &vel.angular);
    }

    pub fn getVelocity(self: *const JoltBackend, body_id: u64) ?physics.Velocity {
        var lin: [3]f32 = .{ 0, 0, 0 };
        var ang: [3]f32 = .{ 0, 0, 0 };
        if (!c.jolt_world_get_velocity(self.world, body_id, &lin, &ang)) return null;
        return .{ .linear = lin, .angular = ang };
    }

    pub fn applyForce(self: *JoltBackend, body_id: u64, force: [3]f32, torque: [3]f32) void {
        c.jolt_world_apply_force(self.world, body_id, &force, &torque);
    }

    pub fn applyImpulse(self: *JoltBackend, body_id: u64, impulse: [3]f32, angular_impulse: [3]f32) void {
        c.jolt_world_apply_impulse(self.world, body_id, &impulse, &angular_impulse);
    }

    pub fn step(self: *JoltBackend, dt: f32, gravity: [3]f32) !void {
        if (!c.jolt_world_step(self.world, dt, &gravity)) return error.BackendFailed;
    }

    pub fn raycast(self: *JoltBackend, desc: physics.RaycastDesc) ?physics.RaycastHit {
        var entity_u64: u64 = 0;
        var dist: f32 = 0;
        var point: [3]f32 = .{ 0, 0, 0 };
        var normal: [3]f32 = .{ 0, 0, 0 };
        const ex_u64: u64 = if (desc.filter.exclude_entity) |e| @bitCast(e) else 0;
        if (!c.jolt_world_raycast(
            self.world,
            &desc.origin,
            &desc.direction,
            desc.max_distance,
            ex_u64,
            desc.filter.exclude_entity != null,
            desc.filter.include_sensors,
            desc.filter.layers,
            &entity_u64,
            &dist,
            &point,
            &normal,
        )) return null;

        return .{
            .entity = @bitCast(entity_u64),
            .distance = dist,
            .point = point,
            .normal = normal,
        };
    }

    fn cbCapabilities(ctx: *anyopaque) physics.BackendCapabilities {
        const self: *const JoltBackend = @ptrCast(@alignCast(ctx));
        return self.capabilities();
    }

    fn cbCreateBody(ctx: *anyopaque, desc: physics.BodyDesc) anyerror!u64 {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.createBody(desc);
    }

    fn cbDestroyBody(ctx: *anyopaque, body_id: u64) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.destroyBody(body_id);
    }

    fn cbUpdateBody(ctx: *anyopaque, body_id: u64, update: physics.BodyUpdate) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.updateBody(body_id, update);
    }

    fn cbSetPose(ctx: *anyopaque, body_id: u64, pose: physics.BodyPose) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.setPose(body_id, pose);
    }

    fn cbSetKinematicTarget(ctx: *anyopaque, body_id: u64, pose: physics.BodyPose, dt: f32) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.setKinematicTarget(body_id, pose, dt);
    }

    fn cbGetPose(ctx: *anyopaque, body_id: u64) ?physics.BodyPose {
        const self: *const JoltBackend = @ptrCast(@alignCast(ctx));
        return self.getPose(body_id);
    }

    fn cbSetVelocity(ctx: *anyopaque, body_id: u64, vel: physics.Velocity) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.setVelocity(body_id, vel);
    }

    fn cbGetVelocity(ctx: *anyopaque, body_id: u64) ?physics.Velocity {
        const self: *const JoltBackend = @ptrCast(@alignCast(ctx));
        return self.getVelocity(body_id);
    }

    fn cbApplyForce(ctx: *anyopaque, body_id: u64, force: [3]f32, torque: [3]f32) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.applyForce(body_id, force, torque);
    }

    fn cbApplyImpulse(ctx: *anyopaque, body_id: u64, impulse: [3]f32, angular_impulse: [3]f32) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.applyImpulse(body_id, impulse, angular_impulse);
    }

    fn cbStep(ctx: *anyopaque, dt: f32, gravity: [3]f32) anyerror!void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        try self.step(dt, gravity);
    }

    fn cbRaycast(ctx: *anyopaque, desc: physics.RaycastDesc) ?physics.RaycastHit {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.raycast(desc);
    }

    const backend_vtable = physics.PhysicsBackendVTable{
        .capabilities = cbCapabilities,
        .create_body = cbCreateBody,
        .destroy_body = cbDestroyBody,
        .update_body = cbUpdateBody,
        .set_pose = cbSetPose,
        .set_kinematic_target = cbSetKinematicTarget,
        .get_pose = cbGetPose,
        .set_velocity = cbSetVelocity,
        .get_velocity = cbGetVelocity,
        .apply_force = cbApplyForce,
        .apply_impulse = cbApplyImpulse,
        .step = cbStep,
        .raycast = cbRaycast,
    };
};

fn buildModule(raw_app: *anyopaque) !void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));
    const svc = app.resources.get(physics.PhysicsService) orelse return error.MissingPhysicsService;

    try app.resources.insert(JoltBackend, try JoltBackend.initWithConfig(svc.config));
    errdefer _ = app.resources.remove(JoltBackend);
    const backend = app.resources.get(JoltBackend).?;
    try backend.attachTo(svc);
}

fn stopModule(raw_app: *anyopaque) void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));
    if (app.resources.get(physics.PhysicsService)) |svc| {
        svc.unregisterBackend(MODULE_OWNER_ID) catch {};
    }
    _ = app.resources.remove(JoltBackend);
}

pub fn module() engine.Module {
    return .{
        .descriptor = .{
            .id = "official.physics.jolt",
            .version = "0.2.0",
            .required_capabilities = &.{"engine.physics/1"},
        },
        .build = buildModule,
        .rollback = stopModule,
        .stop = stopModule,
    };
}
