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
    pub extern "c" fn jolt_world_destroy(world: *JoltWorld) void;
    pub extern "c" fn jolt_world_create_body(
        world: *JoltWorld,
        entity_u64: u64,
        pos: *const [3]f32,
        body_type: u8,
        mass: f32,
        linear_damping: f32,
        angular_damping: f32,
        lock_rotation: bool,
        shape_kind: u8,
        dim0: f32,
        dim1: f32,
        dim2: f32,
        friction: f32,
        restitution: f32,
        is_sensor: bool,
    ) u64;
    pub extern "c" fn jolt_world_destroy_body(world: *JoltWorld, body_handle: u64) void;
    pub extern "c" fn jolt_world_set_transform(world: *JoltWorld, body_handle: u64, pos: *const [3]f32, rot_euler: *const [3]f32) void;
    pub extern "c" fn jolt_world_get_transform(world: *JoltWorld, body_handle: u64, out_pos: *[3]f32, out_rot_euler: *[3]f32) bool;
    pub extern "c" fn jolt_world_set_velocity(world: *JoltWorld, body_handle: u64, vel: *const [3]f32, ang_vel: *const [3]f32) void;
    pub extern "c" fn jolt_world_get_velocity(world: *JoltWorld, body_handle: u64, out_vel: *[3]f32, out_ang_vel: *[3]f32) bool;
    pub extern "c" fn jolt_world_apply_force(world: *JoltWorld, body_handle: u64, force: *const [3]f32) void;
    pub extern "c" fn jolt_world_apply_impulse(world: *JoltWorld, body_handle: u64, impulse: *const [3]f32) void;
    pub extern "c" fn jolt_world_step(world: *JoltWorld, dt: f32, gravity: *const [3]f32) void;
    pub extern "c" fn jolt_world_raycast(
        world: *JoltWorld,
        origin: *const [3]f32,
        dir: *const [3]f32,
        max_distance: f32,
        out_entity_u64: *u64,
        out_distance: *f32,
        out_point: *[3]f32,
        out_normal: *[3]f32,
    ) bool;
};

pub const MODULE_OWNER_ID: u64 = 2013;

pub const JoltBackend = struct {
    world: *c.JoltWorld,

    pub fn init() !JoltBackend {
        const w = c.jolt_world_create() orelse return error.JoltInitFailed;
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
            .sensors = true,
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

        const lock_rot = desc.body.lock_rotation or
            (desc.locked_axes.lock_rotation_x and desc.locked_axes.lock_rotation_y and desc.locked_axes.lock_rotation_z);
        const entity_u64: u64 = @bitCast(desc.entity);
        const handle = c.jolt_world_create_body(
            self.world,
            entity_u64,
            &desc.pose.pos,
            body_type,
            desc.mass_properties.mass,
            desc.body.linear_damping,
            desc.body.angular_damping,
            lock_rot,
            shape_kind,
            dim0,
            dim1,
            dim2,
            col.material.friction,
            col.material.restitution,
            col.is_sensor,
        );
        if (handle == 0) return error.CreateBodyFailed;

        // Honor initial orientation immediately.
        const euler = physics.quatToEuler(desc.pose.rot);
        c.jolt_world_set_transform(self.world, handle, &desc.pose.pos, &euler);
        return handle;
    }

    pub fn destroyBody(self: *JoltBackend, body_id: u64) void {
        c.jolt_world_destroy_body(self.world, body_id);
    }

    pub fn setPose(self: *JoltBackend, body_id: u64, pose: physics.BodyPose) void {
        const euler = physics.quatToEuler(pose.rot);
        c.jolt_world_set_transform(self.world, body_id, &pose.pos, &euler);
    }

    pub fn getPose(self: *JoltBackend, body_id: u64) ?physics.BodyPose {
        var pos: [3]f32 = .{ 0, 0, 0 };
        var rot_euler: [3]f32 = .{ 0, 0, 0 };
        if (!c.jolt_world_get_transform(self.world, body_id, &pos, &rot_euler)) return null;
        return .{ .pos = pos, .rot = physics.eulerToQuat(rot_euler) };
    }

    pub fn setVelocity(self: *JoltBackend, body_id: u64, vel: physics.Velocity) void {
        c.jolt_world_set_velocity(self.world, body_id, &vel.linear, &vel.angular);
    }

    pub fn getVelocity(self: *JoltBackend, body_id: u64) ?physics.Velocity {
        var lin: [3]f32 = .{ 0, 0, 0 };
        var ang: [3]f32 = .{ 0, 0, 0 };
        if (!c.jolt_world_get_velocity(self.world, body_id, &lin, &ang)) return null;
        return .{ .linear = lin, .angular = ang };
    }

    pub fn applyForce(self: *JoltBackend, body_id: u64, force: [3]f32, _: [3]f32) void {
        c.jolt_world_apply_force(self.world, body_id, &force);
    }

    pub fn applyImpulse(self: *JoltBackend, body_id: u64, impulse: [3]f32, _: [3]f32) void {
        c.jolt_world_apply_impulse(self.world, body_id, &impulse);
    }

    pub fn step(self: *JoltBackend, dt: f32, gravity: [3]f32) void {
        c.jolt_world_step(self.world, dt, &gravity);
    }

    pub fn raycast(self: *JoltBackend, desc: physics.RaycastDesc) ?physics.RaycastHit {
        var entity_u64: u64 = 0;
        var dist: f32 = 0;
        var point: [3]f32 = .{ 0, 0, 0 };
        var normal: [3]f32 = .{ 0, 0, 0 };
        if (!c.jolt_world_raycast(
            self.world,
            &desc.origin,
            &desc.direction,
            desc.max_distance,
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

    fn cbSetPose(ctx: *anyopaque, body_id: u64, pose: physics.BodyPose) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.setPose(body_id, pose);
    }

    fn cbGetPose(ctx: *anyopaque, body_id: u64) ?physics.BodyPose {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.getPose(body_id);
    }

    fn cbSetVelocity(ctx: *anyopaque, body_id: u64, vel: physics.Velocity) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.setVelocity(body_id, vel);
    }

    fn cbGetVelocity(ctx: *anyopaque, body_id: u64) ?physics.Velocity {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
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
        self.step(dt, gravity);
    }

    fn cbRaycast(ctx: *anyopaque, desc: physics.RaycastDesc) ?physics.RaycastHit {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.raycast(desc);
    }

    const backend_vtable = physics.PhysicsBackendVTable{
        .capabilities = cbCapabilities,
        .create_body = cbCreateBody,
        .destroy_body = cbDestroyBody,
        .set_pose = cbSetPose,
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

    try app.resources.insert(JoltBackend, try JoltBackend.init());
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
