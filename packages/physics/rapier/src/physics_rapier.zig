//! Optional Rapier3D Physics Backend Package (`official.physics.rapier`).
//!
//! Wraps `zengy_rapier_ffi` (compiled from Rust via `cargo build --release`
//! on the user's machine) and implements `physics.PhysicsBackendVTable`.

const engine = @import("engine");
const physics = @import("physics");

const c = struct {
    pub const RapierWorld = opaque {};
    pub extern "c" fn rapier_world_create() ?*RapierWorld;
    pub extern "c" fn rapier_world_destroy(world: *RapierWorld) void;
    pub extern "c" fn rapier_world_create_body(
        world: *RapierWorld,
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
    pub extern "c" fn rapier_world_destroy_body(world: *RapierWorld, body_handle: u64) void;
    pub extern "c" fn rapier_world_get_transform(world: *RapierWorld, body_handle: u64, out_pos: *[3]f32, out_rot_euler: *[3]f32) bool;
    pub extern "c" fn rapier_world_apply_impulse(world: *RapierWorld, body_handle: u64, impulse: *const [3]f32) void;
    pub extern "c" fn rapier_world_step(world: *RapierWorld, dt: f32, gravity: *const [3]f32) void;
};

pub const MODULE_OWNER_ID: u64 = 2014;

pub const RapierBackend = struct {
    world: *c.RapierWorld,

    pub fn init() !RapierBackend {
        const w = c.rapier_world_create() orelse return error.RapierInitFailed;
        return .{ .world = w };
    }

    pub fn deinit(self: *RapierBackend) void {
        c.rapier_world_destroy(self.world);
    }

    pub fn attachTo(self: *RapierBackend, svc: *physics.PhysicsService) !void {
        try svc.registerBackend(MODULE_OWNER_ID, &backend_vtable, self);
    }

    pub fn capabilities(_: *const RapierBackend) physics.BackendCapabilities {
        return .{
            .rigid_bodies = true,
            .sensors = false,
        };
    }

    pub fn createBody(self: *RapierBackend, desc: physics.BodyDesc) !u64 {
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
        const h = c.rapier_world_create_body(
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
        if (h == 0) return error.CreateBodyFailed;
        return h;
    }

    pub fn destroyBody(self: *RapierBackend, body_id: u64) void {
        c.rapier_world_destroy_body(self.world, body_id);
    }

    pub fn setPose(_: *RapierBackend, _: u64, _: physics.BodyPose) void {}

    pub fn getPose(self: *RapierBackend, body_id: u64) ?physics.BodyPose {
        var pos: [3]f32 = .{ 0, 0, 0 };
        var rot: [3]f32 = .{ 0, 0, 0 };
        if (!c.rapier_world_get_transform(self.world, body_id, &pos, &rot)) return null;
        return .{ .pos = pos, .rot = physics.eulerToQuat(rot) };
    }

    pub fn applyImpulse(self: *RapierBackend, body_id: u64, impulse: [3]f32, _: [3]f32) void {
        c.rapier_world_apply_impulse(self.world, body_id, &impulse);
    }

    pub fn step(self: *RapierBackend, dt: f32, gravity: [3]f32) void {
        c.rapier_world_step(self.world, dt, &gravity);
    }

    fn cbCapabilities(ctx: *anyopaque) physics.BackendCapabilities {
        const self: *const RapierBackend = @ptrCast(@alignCast(ctx));
        return self.capabilities();
    }

    fn cbCreateBody(ctx: *anyopaque, desc: physics.BodyDesc) anyerror!u64 {
        const self: *RapierBackend = @ptrCast(@alignCast(ctx));
        return self.createBody(desc);
    }

    fn cbDestroyBody(ctx: *anyopaque, body_id: u64) void {
        const self: *RapierBackend = @ptrCast(@alignCast(ctx));
        self.destroyBody(body_id);
    }

    fn cbSetPose(ctx: *anyopaque, body_id: u64, pose: physics.BodyPose) void {
        const self: *RapierBackend = @ptrCast(@alignCast(ctx));
        self.setPose(body_id, pose);
    }

    fn cbGetPose(ctx: *anyopaque, body_id: u64) ?physics.BodyPose {
        const self: *RapierBackend = @ptrCast(@alignCast(ctx));
        return self.getPose(body_id);
    }

    fn cbApplyImpulse(ctx: *anyopaque, body_id: u64, impulse: [3]f32, angular_impulse: [3]f32) void {
        const self: *RapierBackend = @ptrCast(@alignCast(ctx));
        self.applyImpulse(body_id, impulse, angular_impulse);
    }

    fn cbStep(ctx: *anyopaque, dt: f32, gravity: [3]f32) anyerror!void {
        const self: *RapierBackend = @ptrCast(@alignCast(ctx));
        self.step(dt, gravity);
    }

    const backend_vtable = physics.PhysicsBackendVTable{
        .capabilities = cbCapabilities,
        .create_body = cbCreateBody,
        .destroy_body = cbDestroyBody,
        .set_pose = cbSetPose,
        .get_pose = cbGetPose,
        .apply_impulse = cbApplyImpulse,
        .step = cbStep,
    };
};
