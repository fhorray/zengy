//! Optional Jolt Physics Backend Package (`official.physics.jolt`).
//!
//! Implements `physics.PhysicsBackendVTable` backed by JoltPhysics v5.7.0 (C++17)
//! via `jolt_c_api.h` and attaches exclusively to `physics.PhysicsService`.

const std = @import("std");
const engine = @import("engine");
const physics = @import("physics");

const c = struct {
    pub const JoltWorld = opaque {};

    pub const JoltShapeDesc = extern struct {
        kind: u8,
        dim0: f32,
        dim1: f32,
        dim2: f32,
        asset_id: u64,
    };

    pub const JoltCompoundChildDesc = extern struct {
        shape: JoltShapeDesc,
        local_translation: [3]f32,
        local_rotation: [4]f32,
    };

    pub const JoltQueryPredicateFn = *const fn (?*anyopaque, u64, u64) callconv(.c) bool;

    pub const JoltQueryFilter = extern struct {
        exclude_entity: u64,
        has_exclude_entity: bool,
        exclude_collider: u64,
        has_exclude_collider: bool,
        layers: u32,
        include_sensors: bool,
        include_dynamic: bool,
        include_static: bool,
        include_kinematic: bool,
        predicate: ?JoltQueryPredicateFn,
        predicate_ctx: ?*anyopaque,
    };

    pub const JoltRaycastHit = extern struct {
        entity: u64,
        collider_entity: u64,
        distance: f32,
        point: [3]f32,
        normal: [3]f32,
    };

    pub const JoltOverlapHit = extern struct {
        entity: u64,
        collider_entity: u64,
    };

    pub const JoltClosestPointResult = extern struct {
        entity: u64,
        collider_entity: u64,
        point: [3]f32,
        normal: [3]f32,
        distance: f32,
        is_inside: bool,
    };

    pub const JoltBodyState = extern struct {
        pos: [3]f32,
        rot: [4]f32,
        linear_vel: [3]f32,
        angular_vel: [3]f32,
        is_sleeping: bool,
        is_enabled: bool,
    };

    pub const JoltCollisionEvent = extern struct {
        entity_a: u64,
        entity_b: u64,
        collider_entity_a: u64,
        collider_entity_b: u64,
        phase: u8,
        kind: u8,
        is_sensor: bool,
        has_impulse: bool,
        normal: [3]f32,
        point: [3]f32,
        penetration_depth: f32,
        relative_velocity: [3]f32,
        impulse: f32,
    };

    pub const JoltContactModInfo = extern struct {
        entity_a: u64,
        entity_b: u64,
        collider_entity_a: u64,
        collider_entity_b: u64,
        point: [3]f32,
        normal: [3]f32,
        penetration_depth: f32,
        is_sensor: bool,
    };

    pub const JoltContactSettings = extern struct {
        friction: f32,
        restitution: f32,
        surface_velocity: [3]f32,
        mass_scale_a: f32,
        mass_scale_b: f32,
        is_sensor: bool,
        enabled: bool,
    };

    pub const JoltFilterContactFn = *const fn (?*anyopaque, u64, u64) callconv(.c) bool;
    pub const JoltModifyContactFn = *const fn (?*anyopaque, u64, u64, *[3]f32) callconv(.c) void;
    pub const JoltModifyContactSettingsFn = *const fn (?*anyopaque, *const JoltContactModInfo, *JoltContactSettings) callconv(.c) void;

    pub const JoltPhysicsHooks = extern struct {
        filter_contact: ?JoltFilterContactFn,
        modify_contact: ?JoltModifyContactFn,
        modify_contact_settings: ?JoltModifyContactSettingsFn,
        context: ?*anyopaque,
    };

    pub const JoltJointDesc = extern struct {
        kind: u8,
        collide_connected: bool,
        has_break_force: bool,
        break_force: f32,
        has_break_torque: bool,
        break_torque: f32,
        anchor_a: [3]f32,
        anchor_b: [3]f32,
        rot_a: [4]f32,
        rot_b: [4]f32,
        axis_a: [3]f32,
        axis_b: [3]f32,
        has_limits: bool,
        limit_min: f32,
        limit_max: f32,
        limit_stiffness: f32,
        limit_damping: f32,
        has_motor: bool,
        motor_enabled: bool,
        motor_target_velocity: f32,
        motor_target_position: f32,
        motor_max_force: f32,
        motor_stiffness: f32,
        motor_damping: f32,
        has_cone_limit: bool,
        cone_limit_angle: f32,
        min_distance: f32,
        max_distance: f32,
        distance_stiffness: f32,
        distance_damping: f32,
    };

    pub const JoltDebugLine = extern struct {
        start: [3]f32,
        end: [3]f32,
        color: [4]f32,
    };

    pub const JoltCharacterDesc = extern struct {
        shape: JoltShapeDesc,
        position: [3]f32,
        rotation: [4]f32,
        up: [3]f32,
        mass: f32,
        max_strength: f32,
        max_slope_angle_rad: f32,
        character_padding: f32,
        predictive_contact_distance: f32,
        penetration_recovery_speed: f32,
        shape_offset: [3]f32,
        create_inner_body: bool,
        entity_u64: u64,
        layer_memberships: u32,
        layer_filters: u32,
    };

    pub const JoltCharacterUpdateSettings = extern struct {
        stick_to_floor_step_down: [3]f32,
        walk_stairs_step_up: [3]f32,
        walk_stairs_min_step_forward: f32,
        walk_stairs_step_forward_test: f32,
        walk_stairs_cos_angle_forward_contact: f32,
        walk_stairs_step_down_extra: [3]f32,
    };

    pub const JoltCharacterContactInfo = extern struct {
        entity: u64,
        collider_entity: u64,
        position: [3]f32,
        linear_velocity: [3]f32,
        contact_normal: [3]f32,
        surface_normal: [3]f32,
        distance: f32,
        is_sensor: bool,
        had_collision: bool,
        can_push_character: bool,
    };

    pub extern "c" fn jolt_world_create() ?*JoltWorld;
    pub extern "c" fn jolt_world_create_ex(
        max_bodies: u32,
        max_body_pairs: u32,
        max_contact_constraints: u32,
        worker_threads: u32,
        temp_memory_bytes: usize,
    ) ?*JoltWorld;
    pub extern "c" fn jolt_world_destroy(world: *JoltWorld) void;

    pub extern "c" fn jolt_world_create_convex_hull(world: *JoltWorld, points_xyz: [*]const f32, point_count: usize) u64;
    pub extern "c" fn jolt_world_create_triangle_mesh(
        world: *JoltWorld,
        vertices_xyz: [*]const f32,
        vertex_count: usize,
        indices: [*]const u32,
        index_count: usize,
    ) u64;
    pub extern "c" fn jolt_world_create_heightfield(
        world: *JoltWorld,
        rows: u32,
        cols: u32,
        heights: [*]const f32,
        scale: *const [3]f32,
    ) u64;
    pub extern "c" fn jolt_world_create_compound_shape(
        world: *JoltWorld,
        children: [*]const JoltCompoundChildDesc,
        child_count: usize,
    ) u64;
    pub extern "c" fn jolt_world_destroy_shape(world: *JoltWorld, shape_id: u64) void;

    pub extern "c" fn jolt_world_create_body(
        world: *JoltWorld,
        entity_u64: u64,
        pos: *const [3]f32,
        rot_quat: *const [4]f32,
        body_type: u8,
        mass: f32,
        center_of_mass: *const [3]f32,
        has_inertia_diagonal: bool,
        inertia_diagonal: *const [3]f32,
        linear_damping: f32,
        angular_damping: f32,
        gravity_scale: f32,
        lock_axes_mask: u8,
        lock_rotation: bool,
        can_sleep: bool,
        start_asleep: bool,
        ccd: bool,
        has_initial_collider: bool,
        initial_shape: ?*const JoltShapeDesc,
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
        center_of_mass: *const [3]f32,
        has_inertia_diagonal: bool,
        inertia_diagonal: *const [3]f32,
        linear_damping: f32,
        angular_damping: f32,
        gravity_scale: f32,
        lock_axes_mask: u8,
        can_sleep: bool,
        ccd: bool,
    ) void;

    pub extern "c" fn jolt_world_create_collider(
        world: *JoltWorld,
        body_handle: u64,
        collider_entity_u64: u64,
        shape: *const JoltShapeDesc,
        local_pos: *const [3]f32,
        local_rot: *const [4]f32,
        friction: f32,
        restitution: f32,
        is_sensor: bool,
        layer_memberships: u32,
        layer_filters: u32,
    ) u64;
    pub extern "c" fn jolt_world_destroy_collider(world: *JoltWorld, collider_id: u64) void;
    pub extern "c" fn jolt_world_update_collider(
        world: *JoltWorld,
        collider_id: u64,
        has_shape: bool,
        shape: ?*const JoltShapeDesc,
        local_pos: *const [3]f32,
        local_rot: *const [4]f32,
        friction: f32,
        restitution: f32,
        is_sensor: bool,
        layer_memberships: u32,
        layer_filters: u32,
    ) bool;

    pub extern "c" fn jolt_world_set_transform(world: *JoltWorld, body_handle: u64, pos: *const [3]f32, rot_quat: *const [4]f32) void;
    pub extern "c" fn jolt_world_move_kinematic(world: *JoltWorld, body_handle: u64, pos: *const [3]f32, rot_quat: *const [4]f32, dt: f32) void;
    pub extern "c" fn jolt_world_get_transform(world: *JoltWorld, body_handle: u64, out_pos: *[3]f32, out_quat: *[4]f32) bool;
    pub extern "c" fn jolt_world_set_velocity(world: *JoltWorld, body_handle: u64, vel: *const [3]f32, ang_vel: *const [3]f32) void;
    pub extern "c" fn jolt_world_get_velocity(world: *JoltWorld, body_handle: u64, out_vel: *[3]f32, out_ang_vel: *[3]f32) bool;
    pub extern "c" fn jolt_world_apply_force(world: *JoltWorld, body_handle: u64, force: *const [3]f32, torque: *const [3]f32) void;
    pub extern "c" fn jolt_world_apply_impulse(world: *JoltWorld, body_handle: u64, impulse: *const [3]f32, angular_impulse: *const [3]f32) void;
    pub extern "c" fn jolt_world_apply_force_at_point(world: *JoltWorld, body_handle: u64, force: *const [3]f32, point: *const [3]f32) void;
    pub extern "c" fn jolt_world_apply_impulse_at_point(world: *JoltWorld, body_handle: u64, impulse: *const [3]f32, point: *const [3]f32) void;
    pub extern "c" fn jolt_world_apply_torque(world: *JoltWorld, body_handle: u64, torque: *const [3]f32) void;
    pub extern "c" fn jolt_world_get_point_velocity(world: *JoltWorld, body_handle: u64, point: *const [3]f32, out_vel: *[3]f32) bool;
    pub extern "c" fn jolt_world_set_mass_properties(
        world: *JoltWorld,
        body_handle: u64,
        mass: f32,
        center_of_mass: *const [3]f32,
        has_inertia_diagonal: bool,
        inertia_diagonal: *const [3]f32,
    ) void;
    pub extern "c" fn jolt_world_sleep(world: *JoltWorld, body_handle: u64) void;
    pub extern "c" fn jolt_world_wake_up(world: *JoltWorld, body_handle: u64) void;
    pub extern "c" fn jolt_world_is_sleeping(world: *JoltWorld, body_handle: u64, out_sleeping: *bool) bool;
    pub extern "c" fn jolt_world_get_body_bounds(world: *JoltWorld, body_handle: u64, out_min: *[3]f32, out_max: *[3]f32) bool;
    pub extern "c" fn jolt_world_set_body_enabled(world: *JoltWorld, body_handle: u64, enabled: bool) void;
    pub extern "c" fn jolt_world_get_body_state(world: *JoltWorld, body_handle: u64, out_state: *JoltBodyState) bool;
    pub extern "c" fn jolt_world_step(world: *JoltWorld, dt: f32, gravity: *const [3]f32) bool;

    pub extern "c" fn jolt_world_raycast(
        world: *JoltWorld,
        origin: *const [3]f32,
        dir: *const [3]f32,
        max_distance: f32,
        filter: *const JoltQueryFilter,
        out_hit: *JoltRaycastHit,
    ) bool;
    pub extern "c" fn jolt_world_raycast_all(
        world: *JoltWorld,
        origin: *const [3]f32,
        dir: *const [3]f32,
        max_distance: f32,
        filter: *const JoltQueryFilter,
        out_hits: [*]JoltRaycastHit,
        out_cap: usize,
        out_truncated: *bool,
    ) usize;
    pub extern "c" fn jolt_world_shape_cast(
        world: *JoltWorld,
        shape: *const JoltShapeDesc,
        origin: *const [3]f32,
        rotation: *const [4]f32,
        dir: *const [3]f32,
        max_distance: f32,
        filter: *const JoltQueryFilter,
        out_hit: *JoltRaycastHit,
    ) bool;
    pub extern "c" fn jolt_world_shape_cast_all(
        world: *JoltWorld,
        shape: *const JoltShapeDesc,
        origin: *const [3]f32,
        rotation: *const [4]f32,
        dir: *const [3]f32,
        max_distance: f32,
        filter: *const JoltQueryFilter,
        out_hits: [*]JoltRaycastHit,
        out_cap: usize,
        out_truncated: *bool,
    ) usize;
    pub extern "c" fn jolt_world_overlap_sphere(
        world: *JoltWorld,
        center: *const [3]f32,
        radius: f32,
        filter: *const JoltQueryFilter,
        out_hits: [*]JoltOverlapHit,
        out_cap: usize,
        out_truncated: *bool,
    ) usize;
    pub extern "c" fn jolt_world_overlap_box(
        world: *JoltWorld,
        center: *const [3]f32,
        half_extents: *const [3]f32,
        rotation: *const [4]f32,
        filter: *const JoltQueryFilter,
        out_hits: [*]JoltOverlapHit,
        out_cap: usize,
        out_truncated: *bool,
    ) usize;
    pub extern "c" fn jolt_world_overlap_capsule(
        world: *JoltWorld,
        center: *const [3]f32,
        radius: f32,
        half_height: f32,
        rotation: *const [4]f32,
        filter: *const JoltQueryFilter,
        out_hits: [*]JoltOverlapHit,
        out_cap: usize,
        out_truncated: *bool,
    ) usize;
    pub extern "c" fn jolt_world_overlap_shape(
        world: *JoltWorld,
        shape: *const JoltShapeDesc,
        position: *const [3]f32,
        rotation: *const [4]f32,
        filter: *const JoltQueryFilter,
        out_hits: [*]JoltOverlapHit,
        out_cap: usize,
        out_truncated: *bool,
    ) usize;
    pub extern "c" fn jolt_world_closest_point(
        world: *JoltWorld,
        point: *const [3]f32,
        max_distance: f32,
        filter: *const JoltQueryFilter,
        out_result: *JoltClosestPointResult,
    ) bool;
    pub extern "c" fn jolt_world_intersects(
        world: *JoltWorld,
        shape: *const JoltShapeDesc,
        position: *const [3]f32,
        rotation: *const [4]f32,
        filter: *const JoltQueryFilter,
    ) bool;

    pub extern "c" fn jolt_world_drain_events(world: *JoltWorld, out_events: [*]JoltCollisionEvent, out_cap: usize) usize;
    pub extern "c" fn jolt_world_clear_events(world: *JoltWorld) usize;
    pub extern "c" fn jolt_world_set_hooks(world: *JoltWorld, hooks: *const JoltPhysicsHooks) void;

    pub extern "c" fn jolt_world_create_joint(world: *JoltWorld, body_a_handle: u64, body_b_handle: u64, desc: *const JoltJointDesc) u64;
    pub extern "c" fn jolt_world_destroy_joint(world: *JoltWorld, joint_id: u64) void;
    pub extern "c" fn jolt_world_update_joint(world: *JoltWorld, joint_id: u64, desc: *const JoltJointDesc) bool;
    pub extern "c" fn jolt_world_is_joint_broken(world: *JoltWorld, joint_id: u64, out_broken: *bool) bool;

    pub extern "c" fn jolt_world_debug_draw(world: *JoltWorld, out_lines: [*]JoltDebugLine, out_cap: usize) usize;

    pub extern "c" fn jolt_character_create(world: *JoltWorld, desc: *const JoltCharacterDesc) u64;
    pub extern "c" fn jolt_character_destroy(world: *JoltWorld, char_id: u64) void;
    pub extern "c" fn jolt_character_update(world: *JoltWorld, char_id: u64, dt: f32, gravity: *const [3]f32, settings: *const JoltCharacterUpdateSettings) void;
    pub extern "c" fn jolt_character_set_position(world: *JoltWorld, char_id: u64, pos: *const [3]f32) void;
    pub extern "c" fn jolt_character_get_position(world: *JoltWorld, char_id: u64, out_pos: *[3]f32) bool;
    pub extern "c" fn jolt_character_set_rotation(world: *JoltWorld, char_id: u64, rot: *const [4]f32) void;
    pub extern "c" fn jolt_character_get_rotation(world: *JoltWorld, char_id: u64, out_rot: *[4]f32) bool;
    pub extern "c" fn jolt_character_set_linear_velocity(world: *JoltWorld, char_id: u64, vel: *const [3]f32) void;
    pub extern "c" fn jolt_character_get_linear_velocity(world: *JoltWorld, char_id: u64, out_vel: *[3]f32) bool;
    pub extern "c" fn jolt_character_get_ground_state(world: *JoltWorld, char_id: u64) u8;
    pub extern "c" fn jolt_character_get_ground_normal(world: *JoltWorld, char_id: u64, out_normal: *[3]f32) bool;
    pub extern "c" fn jolt_character_get_ground_position(world: *JoltWorld, char_id: u64, out_pos: *[3]f32) bool;
    pub extern "c" fn jolt_character_get_ground_velocity(world: *JoltWorld, char_id: u64, out_vel: *[3]f32) bool;
    pub extern "c" fn jolt_character_get_ground_entity(world: *JoltWorld, char_id: u64) u64;
    pub extern "c" fn jolt_character_set_shape(world: *JoltWorld, char_id: u64, shape: *const JoltShapeDesc, max_penetration_depth: f32) bool;
    pub extern "c" fn jolt_character_get_contact_count(world: *JoltWorld, char_id: u64) usize;
    pub extern "c" fn jolt_character_get_contact(world: *JoltWorld, char_id: u64, index: usize, out_info: *JoltCharacterContactInfo) bool;
};

/// Exclusive backend owner ID for `official.physics.jolt`.
pub const MODULE_OWNER_ID: u64 = 2013;

/// Versioned extension service name for Jolt's `CharacterVirtual` controller.
pub const CHARACTER_EXTENSION_NAME: []const u8 = "zengy.physics.jolt.character";
/// Version 1 of the Jolt character extension ABI.
pub const CHARACTER_EXTENSION_VERSION: u32 = 1;

/// Ground support classification returned by `JoltCharacterController.getGroundState`.
pub const CharacterGroundState = enum(u8) {
    on_ground = 0,
    on_steep_ground = 1,
    not_supported = 2,
    in_air = 3,
};

/// Creation descriptor for `JoltCharacterController`.
pub const CharacterDesc = struct {
    shape: physics.ColliderShape = .{ .capsule = .{ .radius = 0.4, .half_height = 0.6 } },
    position: [3]f32 = .{ 0, 0, 0 },
    rotation: [4]f32 = .{ 0, 0, 0, 1 },
    up: [3]f32 = .{ 0, 1, 0 },
    mass: f32 = 70.0,
    max_strength: f32 = 100.0,
    max_slope_angle_rad: f32 = std.math.degreesToRadians(50.0),
    character_padding: f32 = 0.02,
    predictive_contact_distance: f32 = 0.1,
    penetration_recovery_speed: f32 = 1.0,
    shape_offset: [3]f32 = .{ 0, 0, 0 },
    create_inner_body: bool = false,
    entity: engine.EntityHandle = engine.EntityHandle.invalid,
    layer_memberships: u32 = 0xFFFF_FFFF,
    layer_filters: u32 = 0xFFFF_FFFF,
};

/// Movement update parameters for `JoltCharacterController.update`.
pub const CharacterUpdateSettings = struct {
    stick_to_floor_step_down: [3]f32 = .{ 0, -0.5, 0 },
    walk_stairs_step_up: [3]f32 = .{ 0, 0.4, 0 },
    walk_stairs_min_step_forward: f32 = 0.02,
    walk_stairs_step_forward_test: f32 = 0.15,
    walk_stairs_cos_angle_forward_contact: f32 = @cos(std.math.degreesToRadians(75.0)),
    walk_stairs_step_down_extra: [3]f32 = .{ 0, 0, 0 },
};

/// Active contact/obstacle record reported by `JoltCharacterController`.
pub const CharacterContactInfo = struct {
    entity: engine.EntityHandle,
    collider_entity: engine.EntityHandle,
    position: [3]f32,
    linear_velocity: [3]f32,
    contact_normal: [3]f32,
    surface_normal: [3]f32,
    distance: f32,
    is_sensor: bool,
    had_collision: bool,
    can_push_character: bool,
};

/// Virtual character controller backed by `JPH::CharacterVirtual`.
///
/// Single-owner value semantics: this struct holds a retained reference to the
/// backend's `ValidityToken`. Call `deinit()` exactly once to destroy the
/// character (if the backend is still alive) and release the token; do not
/// copy this struct by value and call `deinit()` twice.
pub const JoltCharacterController = struct {
    token: *physics.ValidityToken,
    char_id: u64,
    world: *c.JoltWorld,

    pub fn deinit(self: *JoltCharacterController) void {
        if (self.char_id == 0) return;
        if (self.token.isAlive()) {
            c.jolt_character_destroy(self.world, self.char_id);
        }
        self.char_id = 0;
        self.token.release();
    }

    pub fn update(self: *JoltCharacterController, dt: f32, gravity: [3]f32, settings: CharacterUpdateSettings) !void {
        if (self.char_id == 0 or !self.token.isAlive()) {
            return error.MissingPhysicsBackend;
        }
        const cs = c.JoltCharacterUpdateSettings{
            .stick_to_floor_step_down = settings.stick_to_floor_step_down,
            .walk_stairs_step_up = settings.walk_stairs_step_up,
            .walk_stairs_min_step_forward = settings.walk_stairs_min_step_forward,
            .walk_stairs_step_forward_test = settings.walk_stairs_step_forward_test,
            .walk_stairs_cos_angle_forward_contact = settings.walk_stairs_cos_angle_forward_contact,
            .walk_stairs_step_down_extra = settings.walk_stairs_step_down_extra,
        };
        c.jolt_character_update(self.world, self.char_id, dt, &gravity, &cs);
    }

    pub fn setPosition(self: *JoltCharacterController, pos: [3]f32) void {
        if (self.char_id == 0 or !self.token.isAlive()) return;
        c.jolt_character_set_position(self.world, self.char_id, &pos);
    }

    pub fn getPosition(self: *const JoltCharacterController) [3]f32 {
        var pos: [3]f32 = .{ 0, 0, 0 };
        if (self.char_id == 0 or !self.token.isAlive()) return pos;
        _ = c.jolt_character_get_position(self.world, self.char_id, &pos);
        return pos;
    }

    pub fn setRotation(self: *JoltCharacterController, rot: [4]f32) void {
        if (self.char_id == 0 or !self.token.isAlive()) return;
        c.jolt_character_set_rotation(self.world, self.char_id, &rot);
    }

    pub fn getRotation(self: *const JoltCharacterController) [4]f32 {
        var rot: [4]f32 = .{ 0, 0, 0, 1 };
        if (self.char_id == 0 or !self.token.isAlive()) return rot;
        _ = c.jolt_character_get_rotation(self.world, self.char_id, &rot);
        return rot;
    }

    pub fn setLinearVelocity(self: *JoltCharacterController, vel: [3]f32) void {
        if (self.char_id == 0 or !self.token.isAlive()) return;
        c.jolt_character_set_linear_velocity(self.world, self.char_id, &vel);
    }

    pub fn getLinearVelocity(self: *const JoltCharacterController) [3]f32 {
        var vel: [3]f32 = .{ 0, 0, 0 };
        if (self.char_id == 0 or !self.token.isAlive()) return vel;
        _ = c.jolt_character_get_linear_velocity(self.world, self.char_id, &vel);
        return vel;
    }

    pub fn getGroundState(self: *const JoltCharacterController) CharacterGroundState {
        if (self.char_id == 0 or !self.token.isAlive()) return .in_air;
        const raw = c.jolt_character_get_ground_state(self.world, self.char_id);
        return switch (raw) {
            0 => .on_ground,
            1 => .on_steep_ground,
            2 => .not_supported,
            else => .in_air,
        };
    }

    pub fn isSupported(self: *const JoltCharacterController) bool {
        return self.getGroundState() == .on_ground;
    }

    pub fn getGroundNormal(self: *const JoltCharacterController) [3]f32 {
        var n: [3]f32 = .{ 0, 1, 0 };
        if (self.char_id == 0 or !self.token.isAlive()) return n;
        _ = c.jolt_character_get_ground_normal(self.world, self.char_id, &n);
        return n;
    }

    pub fn getGroundPosition(self: *const JoltCharacterController) [3]f32 {
        var p: [3]f32 = .{ 0, 0, 0 };
        if (self.char_id == 0 or !self.token.isAlive()) return p;
        _ = c.jolt_character_get_ground_position(self.world, self.char_id, &p);
        return p;
    }

    pub fn getGroundVelocity(self: *const JoltCharacterController) [3]f32 {
        var v: [3]f32 = .{ 0, 0, 0 };
        if (self.char_id == 0 or !self.token.isAlive()) return v;
        _ = c.jolt_character_get_ground_velocity(self.world, self.char_id, &v);
        return v;
    }

    pub fn getGroundEntity(self: *const JoltCharacterController) engine.EntityHandle {
        if (self.char_id == 0 or !self.token.isAlive()) return engine.EntityHandle.invalid;
        return @bitCast(c.jolt_character_get_ground_entity(self.world, self.char_id));
    }

    pub fn setShape(self: *JoltCharacterController, shape: physics.ColliderShape, max_penetration_depth: f32) !bool {
        if (self.char_id == 0 or !self.token.isAlive()) {
            return error.MissingPhysicsBackend;
        }
        const cs = shapeToC(shape);
        return c.jolt_character_set_shape(self.world, self.char_id, &cs, max_penetration_depth);
    }

    pub fn getContactCount(self: *const JoltCharacterController) usize {
        if (self.char_id == 0 or !self.token.isAlive()) return 0;
        return c.jolt_character_get_contact_count(self.world, self.char_id);
    }

    pub fn getContact(self: *const JoltCharacterController, index: usize) ?CharacterContactInfo {
        if (self.char_id == 0 or !self.token.isAlive()) return null;
        var info: c.JoltCharacterContactInfo = undefined;
        if (!c.jolt_character_get_contact(self.world, self.char_id, index, &info)) return null;
        return .{
            .entity = @bitCast(info.entity),
            .collider_entity = @bitCast(info.collider_entity),
            .position = info.position,
            .linear_velocity = info.linear_velocity,
            .contact_normal = info.contact_normal,
            .surface_normal = info.surface_normal,
            .distance = info.distance,
            .is_sensor = info.is_sensor,
            .had_collision = info.had_collision,
            .can_push_character = info.can_push_character,
        };
    }
};

/// Versioned backend extension service (`"zengy.physics.jolt.character"`, v1).
///
/// Stores a `ValidityToken` and `JoltWorld` pointer directly instead of a
/// `*JoltBackend` pointer so callers can safely check backend liveness without
/// risking a use-after-free if the backend has been destroyed.
///
/// Note: `validity_token` tracks the lifetime of the underlying `JoltWorld` /
/// `JoltBackend` instance (invalidated on `JoltBackend.deinit()`), rather than
/// registration state on `PhysicsService`.
pub const CharacterExtension = struct {
    version: u32 = CHARACTER_EXTENSION_VERSION,
    validity_token: *physics.ValidityToken,
    world: *c.JoltWorld,

    /// Acquires an owned copy of this extension handle, retaining its `ValidityToken`.
    /// Call `release()` when the owned copy is no longer needed. Returns `null` if
    /// the underlying backend has already been destroyed.
    pub fn acquire(self: *const CharacterExtension) ?CharacterExtension {
        if (!self.validity_token.isAlive()) return null;
        self.validity_token.retain();
        return self.*;
    }

    /// Releases an owned copy obtained from `acquire()`.
    pub fn release(self: *CharacterExtension) void {
        self.validity_token.release();
    }

    /// Creates a `JoltCharacterController` on the associated Jolt world, or
    /// returns `error.MissingPhysicsBackend` if the backend has been destroyed.
    pub fn createCharacter(self: *CharacterExtension, desc: CharacterDesc) !JoltCharacterController {
        if (!self.validity_token.isAlive()) return error.MissingPhysicsBackend;
        return createCharacterOnWorld(self.world, self.validity_token, desc);
    }
};

fn createCharacterOnWorld(world: *c.JoltWorld, token: *physics.ValidityToken, desc: CharacterDesc) !JoltCharacterController {
    if (!token.isAlive()) return error.MissingPhysicsBackend;
    const cd = c.JoltCharacterDesc{
        .shape = shapeToC(desc.shape),
        .position = desc.position,
        .rotation = desc.rotation,
        .up = desc.up,
        .mass = desc.mass,
        .max_strength = desc.max_strength,
        .max_slope_angle_rad = desc.max_slope_angle_rad,
        .character_padding = desc.character_padding,
        .predictive_contact_distance = desc.predictive_contact_distance,
        .penetration_recovery_speed = desc.penetration_recovery_speed,
        .shape_offset = desc.shape_offset,
        .create_inner_body = desc.create_inner_body,
        .entity_u64 = @bitCast(desc.entity),
        .layer_memberships = desc.layer_memberships,
        .layer_filters = desc.layer_filters,
    };
    const id = c.jolt_character_create(world, &cd);
    if (id == 0) return error.BackendFailed;
    token.retain();
    return .{
        .token = token,
        .char_id = id,
        .world = world,
    };
}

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

fn shapeToC(shape: physics.ColliderShape) c.JoltShapeDesc {
    return switch (shape) {
        .box => |b| .{ .kind = 0, .dim0 = b.half_x, .dim1 = b.half_y, .dim2 = b.half_z, .asset_id = 0 },
        .sphere => |s| .{ .kind = 1, .dim0 = s.radius, .dim1 = 0, .dim2 = 0, .asset_id = 0 },
        .capsule => |cap| .{ .kind = 2, .dim0 = cap.radius, .dim1 = cap.half_height, .dim2 = 0, .asset_id = 0 },
        .cylinder => |cyl| .{ .kind = 3, .dim0 = cyl.radius, .dim1 = cyl.half_height, .dim2 = 0, .asset_id = 0 },
        .asset => |h| .{ .kind = 4, .dim0 = 0, .dim1 = 0, .dim2 = 0, .asset_id = h.id },
    };
}

const PredicateBox = struct {
    pred: *const fn (?*anyopaque, engine.EntityHandle, engine.EntityHandle) bool,
    ctx: ?*anyopaque,
};

fn cQueryPredicate(raw_ctx: ?*anyopaque, body_u64: u64, col_u64: u64) callconv(.c) bool {
    const box: *const PredicateBox = @ptrCast(@alignCast(raw_ctx orelse return true));
    return box.pred(box.ctx, @bitCast(body_u64), @bitCast(col_u64));
}

fn queryFilterToC(filter: physics.QueryFilter, pred_box: *PredicateBox) c.JoltQueryFilter {
    var has_pred = false;
    if (filter.predicate) |p| {
        pred_box.* = .{ .pred = p, .ctx = filter.predicate_ctx };
        has_pred = true;
    }
    return .{
        .exclude_entity = if (filter.exclude_entity) |e| @bitCast(e) else 0,
        .has_exclude_entity = filter.exclude_entity != null,
        .exclude_collider = if (filter.exclude_collider) |e| @bitCast(e) else 0,
        .has_exclude_collider = filter.exclude_collider != null,
        .layers = filter.layers,
        .include_sensors = filter.include_sensors,
        .include_dynamic = filter.include_dynamic,
        .include_static = filter.include_static,
        .include_kinematic = filter.include_kinematic,
        .predicate = if (has_pred) cQueryPredicate else null,
        .predicate_ctx = if (has_pred) pred_box else null,
    };
}

fn jointToC(joint: physics.Joint) c.JoltJointDesc {
    var d = std.mem.zeroes(c.JoltJointDesc);
    d.collide_connected = joint.collide_connected;
    if (joint.break_force) |bf| {
        d.has_break_force = true;
        d.break_force = bf;
    }
    if (joint.break_torque) |bt| {
        d.has_break_torque = true;
        d.break_torque = bt;
    }
    switch (joint.kind) {
        .fixed => |f| {
            d.kind = 0;
            d.anchor_a = f.anchor_a;
            d.anchor_b = f.anchor_b;
            d.rot_a = f.rot_a;
            d.rot_b = f.rot_b;
        },
        .hinge => |h| {
            d.kind = 1;
            d.anchor_a = h.anchor_a;
            d.anchor_b = h.anchor_b;
            d.axis_a = h.axis_a;
            d.axis_b = h.axis_b;
            if (h.limits) |lim| {
                d.has_limits = true;
                d.limit_min = lim.min;
                d.limit_max = lim.max;
                d.limit_stiffness = lim.stiffness;
                d.limit_damping = lim.damping;
            }
            if (h.motor) |mot| {
                d.has_motor = true;
                d.motor_enabled = mot.enabled;
                d.motor_target_velocity = mot.target_velocity;
                d.motor_target_position = mot.target_position;
                d.motor_max_force = mot.max_force;
                d.motor_stiffness = mot.stiffness;
                d.motor_damping = mot.damping;
            }
        },
        .slider => |s| {
            d.kind = 2;
            d.anchor_a = s.anchor_a;
            d.anchor_b = s.anchor_b;
            d.axis_a = s.axis_a;
            d.axis_b = s.axis_b;
            if (s.limits) |lim| {
                d.has_limits = true;
                d.limit_min = lim.min;
                d.limit_max = lim.max;
                d.limit_stiffness = lim.stiffness;
                d.limit_damping = lim.damping;
            }
            if (s.motor) |mot| {
                d.has_motor = true;
                d.motor_enabled = mot.enabled;
                d.motor_target_velocity = mot.target_velocity;
                d.motor_target_position = mot.target_position;
                d.motor_max_force = mot.max_force;
                d.motor_stiffness = mot.stiffness;
                d.motor_damping = mot.damping;
            }
        },
        .ball => |b| {
            d.kind = 3;
            d.anchor_a = b.anchor_a;
            d.anchor_b = b.anchor_b;
            if (b.cone_limit_angle) |ang| {
                d.has_cone_limit = true;
                d.cone_limit_angle = ang;
            }
        },
        .distance => |dist| {
            d.kind = 4;
            d.anchor_a = dist.anchor_a;
            d.anchor_b = dist.anchor_b;
            d.min_distance = dist.min_distance;
            d.max_distance = dist.max_distance;
            d.distance_stiffness = dist.stiffness;
            d.distance_damping = dist.damping;
        },
    }
    return d;
}

/// JoltPhysics backend implementing `physics.PhysicsBackendVTable`.
pub const JoltBackend = struct {
    world: *c.JoltWorld,
    hooks: physics.PhysicsHooks = .{},
    character_ext: CharacterExtension = undefined,
    validity_token: *physics.ValidityToken,
    dynamic_plugin_mode: bool = false,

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
        errdefer c.jolt_world_destroy(w);
        const tok = try physics.ValidityToken.createWithAllocator(std.heap.c_allocator);
        return .{
            .world = w,
            .validity_token = tok,
        };
    }

    /// Initializes a `JoltBackend` configured for C-ABI dynamic plugin loading
    /// (without registering the Zig-only `CharacterExtension` service).
    pub fn initForDynamicPlugin(cfg: physics.PhysicsConfig) !JoltBackend {
        var backend = try initWithConfig(cfg);
        backend.dynamic_plugin_mode = true;
        return backend;
    }

    pub fn deinit(self: *JoltBackend) void {
        self.validity_token.invalidate();
        c.jolt_world_destroy(self.world);
        self.validity_token.release();
    }

    pub fn vtable() *const physics.PhysicsBackendVTable {
        return &backend_vtable;
    }

    pub fn attachTo(self: *JoltBackend, svc: *physics.PhysicsService) !void {
        self.character_ext = .{
            .version = CHARACTER_EXTENSION_VERSION,
            .validity_token = self.validity_token,
            .world = self.world,
        };
        try svc.registerBackend(MODULE_OWNER_ID, &backend_vtable, self);
        errdefer svc.unregisterBackend(MODULE_OWNER_ID) catch {};
        try svc.registerExtension(
            MODULE_OWNER_ID,
            CHARACTER_EXTENSION_NAME,
            CHARACTER_EXTENSION_VERSION,
            &self.character_ext,
            @sizeOf(CharacterExtension),
            null,
        );
    }

    pub fn createCharacter(self: *JoltBackend, desc: CharacterDesc) !JoltCharacterController {
        return createCharacterOnWorld(self.world, self.validity_token, desc);
    }

    pub fn capabilities(self: *const JoltBackend) physics.BackendCapabilities {
        return .{
            .rigid_bodies = true,
            .multiple_colliders = true,
            .sensors = true,
            .sleeping = true,
            .ccd = true,
            .raycast = true,
            .raycast_all = true,
            .shape_cast = true,
            .shape_cast_all = true,
            .overlap = true,
            .closest_point = true,
            .intersects = true,
            .collision_events = true,
            .sensor_events = true,
            .contact_force_events = true,
            .contact_hooks = true,
            .contact_modification = true,
            .contact_mod_friction = true,
            .contact_mod_restitution = true,
            .contact_mod_surface_velocity = true,
            .contact_mod_mass_scale = true,
            .contact_mod_sensor_override = true,
            .joints = true,
            .shape_assets = true,
            .point_forces = true,
            .body_bounds = true,
            .character_controller = !self.dynamic_plugin_mode,
            .debug_draw = true,
        };
    }

    pub fn createBody(self: *JoltBackend, desc: physics.BodyDesc) !u64 {
        const body_type: u8 = switch (desc.body.body_type) {
            .dynamic => 0,
            .static => 1,
            .kinematic => 2,
        };

        var c_shape: c.JoltShapeDesc = undefined;
        var has_initial = false;
        var local_pos: [3]f32 = .{ 0, 0, 0 };
        var local_rot: [4]f32 = .{ 0, 0, 0, 1 };
        var friction: f32 = 0.5;
        var restitution: f32 = 0.0;
        var is_sensor: bool = false;
        var memberships: u32 = 0xFFFF_FFFF;
        var filters: u32 = 0xFFFF_FFFF;

        if (desc.initial_collider) |col| {
            has_initial = true;
            c_shape = shapeToC(col.shape);
            local_pos = col.local_translation;
            local_rot = col.local_rotation;
            friction = col.material.friction;
            restitution = col.material.restitution;
            is_sensor = col.is_sensor;
            memberships = col.layers.memberships;
            filters = col.layers.filters;
        }

        const inertia = desc.mass_properties.inertia_diagonal orelse .{ 1, 1, 1 };
        const entity_u64: u64 = @bitCast(desc.entity);
        const handle = c.jolt_world_create_body(
            self.world,
            entity_u64,
            &desc.pose.pos,
            &desc.pose.rot,
            body_type,
            desc.mass_properties.mass,
            &desc.mass_properties.center_of_mass,
            desc.mass_properties.inertia_diagonal != null,
            &inertia,
            desc.body.linear_damping,
            desc.body.angular_damping,
            desc.gravity_scale.scale,
            lockAxesMask(desc.locked_axes),
            desc.body.lock_rotation,
            desc.body.can_sleep,
            desc.body.start_asleep,
            desc.ccd,
            has_initial,
            if (has_initial) &c_shape else null,
            &local_pos,
            &local_rot,
            friction,
            restitution,
            is_sensor,
            memberships,
            filters,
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
        const inertia = update.mass_properties.inertia_diagonal orelse .{ 1, 1, 1 };
        c.jolt_world_update_body(
            self.world,
            body_id,
            body_type,
            update.mass_properties.mass,
            &update.mass_properties.center_of_mass,
            update.mass_properties.inertia_diagonal != null,
            &inertia,
            update.linear_damping,
            update.angular_damping,
            update.gravity_scale,
            lockAxesMask(update.locked_axes),
            update.can_sleep,
            update.ccd,
        );
    }

    pub fn createCollider(self: *JoltBackend, body_id: u64, desc: physics.ColliderDesc) !u64 {
        const c_shape = shapeToC(desc.shape);
        const col_ent_u64: u64 = if (desc.entity.isValid()) @bitCast(desc.entity) else 0;
        const cid = c.jolt_world_create_collider(
            self.world,
            body_id,
            col_ent_u64,
            &c_shape,
            &desc.local_translation,
            &desc.local_rotation,
            desc.material.friction,
            desc.material.restitution,
            desc.is_sensor,
            desc.layers.memberships,
            desc.layers.filters,
        );
        if (cid == 0) return error.BackendFailed;
        return cid;
    }

    pub fn destroyCollider(self: *JoltBackend, collider_id: u64) void {
        c.jolt_world_destroy_collider(self.world, collider_id);
    }

    pub fn updateCollider(self: *JoltBackend, collider_id: u64, update: physics.ColliderUpdate) !void {
        var c_shape: c.JoltShapeDesc = undefined;
        const has_shape = update.shape != null;
        if (update.shape) |s| {
            c_shape = shapeToC(s);
        }
        if (!c.jolt_world_update_collider(
            self.world,
            collider_id,
            has_shape,
            if (has_shape) &c_shape else null,
            &update.local_translation,
            &update.local_rotation,
            update.material.friction,
            update.material.restitution,
            update.is_sensor,
            update.layers.memberships,
            update.layers.filters,
        )) return error.BackendFailed;
    }

    pub fn createShape(self: *JoltBackend, desc: physics.ShapeAssetDesc) !u64 {
        const sid: u64 = switch (desc) {
            .convex_hull => |ch| blk: {
                if (ch.points.len < 4) return error.InvalidDescriptor;
                break :blk c.jolt_world_create_convex_hull(self.world, @ptrCast(ch.points.ptr), ch.points.len);
            },
            .triangle_mesh => |tm| blk: {
                if (tm.vertices.len < 3 or tm.indices.len < 3) return error.InvalidDescriptor;
                break :blk c.jolt_world_create_triangle_mesh(
                    self.world,
                    @ptrCast(tm.vertices.ptr),
                    tm.vertices.len,
                    tm.indices.ptr,
                    tm.indices.len,
                );
            },
            .heightfield => |hf| blk: {
                if (hf.rows < 2 or hf.cols < 2 or hf.heights.len < @as(usize, hf.rows) * @as(usize, hf.cols)) {
                    return error.InvalidDescriptor;
                }
                break :blk c.jolt_world_create_heightfield(self.world, hf.rows, hf.cols, hf.heights.ptr, &hf.scale);
            },
            .compound => |comp| blk: {
                if (comp.children.len == 0) return error.InvalidDescriptor;
                var stack_buf: [64]c.JoltCompoundChildDesc = undefined;
                var heap_buf: ?[]c.JoltCompoundChildDesc = null;
                defer if (heap_buf) |hb| std.heap.c_allocator.free(hb);
                const slice: []c.JoltCompoundChildDesc = if (comp.children.len <= stack_buf.len)
                    stack_buf[0..comp.children.len]
                else sblk: {
                    heap_buf = std.heap.c_allocator.alloc(c.JoltCompoundChildDesc, comp.children.len) catch return error.BackendFailed;
                    break :sblk heap_buf.?;
                };
                for (comp.children, 0..) |ch, i| {
                    slice[i] = .{
                        .shape = shapeToC(ch.shape),
                        .local_translation = ch.local_translation,
                        .local_rotation = ch.local_rotation,
                    };
                }
                break :blk c.jolt_world_create_compound_shape(self.world, slice.ptr, slice.len);
            },
            .custom => return error.UnsupportedPhysicsCapability,
        };
        if (sid == 0) return error.BackendFailed;
        return sid;
    }

    pub fn destroyShape(self: *JoltBackend, shape_id: u64) void {
        c.jolt_world_destroy_shape(self.world, shape_id);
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

    pub fn applyForceAtPoint(self: *JoltBackend, body_id: u64, force: [3]f32, point: [3]f32) void {
        c.jolt_world_apply_force_at_point(self.world, body_id, &force, &point);
    }

    pub fn applyImpulseAtPoint(self: *JoltBackend, body_id: u64, impulse: [3]f32, point: [3]f32) void {
        c.jolt_world_apply_impulse_at_point(self.world, body_id, &impulse, &point);
    }

    pub fn applyTorque(self: *JoltBackend, body_id: u64, torque: [3]f32) void {
        c.jolt_world_apply_torque(self.world, body_id, &torque);
    }

    pub fn getPointVelocity(self: *const JoltBackend, body_id: u64, point: [3]f32) ?[3]f32 {
        var vel: [3]f32 = .{ 0, 0, 0 };
        if (!c.jolt_world_get_point_velocity(self.world, body_id, &point, &vel)) return null;
        return vel;
    }

    pub fn setMassProperties(self: *JoltBackend, body_id: u64, mass_props: physics.MassProperties) void {
        const inertia = mass_props.inertia_diagonal orelse .{ 1, 1, 1 };
        c.jolt_world_set_mass_properties(
            self.world,
            body_id,
            mass_props.mass,
            &mass_props.center_of_mass,
            mass_props.inertia_diagonal != null,
            &inertia,
        );
    }

    pub fn sleep(self: *JoltBackend, body_id: u64) void {
        c.jolt_world_sleep(self.world, body_id);
    }

    pub fn wakeUp(self: *JoltBackend, body_id: u64) void {
        c.jolt_world_wake_up(self.world, body_id);
    }

    pub fn isSleeping(self: *const JoltBackend, body_id: u64) ?bool {
        var s: bool = false;
        if (!c.jolt_world_is_sleeping(self.world, body_id, &s)) return null;
        return s;
    }

    pub fn getBodyBounds(self: *const JoltBackend, body_id: u64) ?physics.Aabb {
        var mn: [3]f32 = undefined;
        var mx: [3]f32 = undefined;
        if (!c.jolt_world_get_body_bounds(self.world, body_id, &mn, &mx)) return null;
        return .{ .min = mn, .max = mx };
    }

    pub fn setBodyEnabled(self: *JoltBackend, body_id: u64, enabled: bool) void {
        c.jolt_world_set_body_enabled(self.world, body_id, enabled);
    }

    pub fn getBodyState(self: *const JoltBackend, body_id: u64) ?physics.BodyState {
        var st: c.JoltBodyState = undefined;
        if (!c.jolt_world_get_body_state(self.world, body_id, &st)) return null;
        return .{
            .pose = .{ .pos = st.pos, .rot = st.rot },
            .velocity = .{ .linear = st.linear_vel, .angular = st.angular_vel },
            .is_sleeping = st.is_sleeping,
            .is_enabled = st.is_enabled,
        };
    }

    pub fn step(self: *JoltBackend, dt: f32, gravity: [3]f32) !void {
        if (!c.jolt_world_step(self.world, dt, &gravity)) return error.BackendFailed;
    }

    pub fn raycast(self: *JoltBackend, desc: physics.RaycastDesc) ?physics.RaycastHit {
        var pbox: PredicateBox = undefined;
        const cf = queryFilterToC(desc.filter, &pbox);
        var hit: c.JoltRaycastHit = undefined;
        if (!c.jolt_world_raycast(self.world, &desc.origin, &desc.direction, desc.max_distance, &cf, &hit)) {
            return null;
        }
        return .{
            .entity = @bitCast(hit.entity),
            .collider_entity = @bitCast(hit.collider_entity),
            .distance = hit.distance,
            .point = hit.point,
            .normal = hit.normal,
        };
    }

    pub fn raycastAll(self: *JoltBackend, desc: physics.RaycastDesc, out_hits: []physics.RaycastHit) physics.RaycastAllResult {
        var pbox: PredicateBox = undefined;
        const cf = queryFilterToC(desc.filter, &pbox);

        var stack_buf: [256]c.JoltRaycastHit = undefined;
        var heap_buf: ?[]c.JoltRaycastHit = null;
        defer if (heap_buf) |hb| std.heap.c_allocator.free(hb);

        const buf: []c.JoltRaycastHit = if (out_hits.len <= stack_buf.len)
            stack_buf[0..out_hits.len]
        else blk: {
            heap_buf = std.heap.c_allocator.alloc(c.JoltRaycastHit, out_hits.len) catch return .{ .count = 0, .truncated = true };
            break :blk heap_buf.?;
        };

        var truncated: bool = false;
        const count = c.jolt_world_raycast_all(
            self.world,
            &desc.origin,
            &desc.direction,
            desc.max_distance,
            &cf,
            buf.ptr,
            buf.len,
            &truncated,
        );
        for (0..count) |i| {
            out_hits[i] = .{
                .entity = @bitCast(buf[i].entity),
                .collider_entity = @bitCast(buf[i].collider_entity),
                .distance = buf[i].distance,
                .point = buf[i].point,
                .normal = buf[i].normal,
            };
        }
        return .{ .count = count, .truncated = truncated };
    }

    pub fn shapeCast(self: *JoltBackend, desc: physics.ShapeCastDesc) ?physics.ShapeCastHit {
        var pbox: PredicateBox = undefined;
        const cf = queryFilterToC(desc.filter, &pbox);
        const cs = shapeToC(desc.shape);
        var hit: c.JoltRaycastHit = undefined;
        if (!c.jolt_world_shape_cast(
            self.world,
            &cs,
            &desc.origin,
            &desc.rotation,
            &desc.direction,
            desc.max_distance,
            &cf,
            &hit,
        )) return null;
        return .{
            .entity = @bitCast(hit.entity),
            .collider_entity = @bitCast(hit.collider_entity),
            .distance = hit.distance,
            .point = hit.point,
            .normal = hit.normal,
        };
    }

    pub fn shapeCastAll(self: *JoltBackend, desc: physics.ShapeCastDesc, out_hits: []physics.ShapeCastHit) physics.ShapeCastAllResult {
        var pbox: PredicateBox = undefined;
        const cf = queryFilterToC(desc.filter, &pbox);
        const cs = shapeToC(desc.shape);

        var stack_buf: [256]c.JoltRaycastHit = undefined;
        var heap_buf: ?[]c.JoltRaycastHit = null;
        defer if (heap_buf) |hb| std.heap.c_allocator.free(hb);

        const buf: []c.JoltRaycastHit = if (out_hits.len <= stack_buf.len)
            stack_buf[0..out_hits.len]
        else blk: {
            heap_buf = std.heap.c_allocator.alloc(c.JoltRaycastHit, out_hits.len) catch return .{ .count = 0, .truncated = true };
            break :blk heap_buf.?;
        };

        var truncated: bool = false;
        const count = c.jolt_world_shape_cast_all(
            self.world,
            &cs,
            &desc.origin,
            &desc.rotation,
            &desc.direction,
            desc.max_distance,
            &cf,
            buf.ptr,
            buf.len,
            &truncated,
        );
        for (0..count) |i| {
            out_hits[i] = .{
                .entity = @bitCast(buf[i].entity),
                .collider_entity = @bitCast(buf[i].collider_entity),
                .distance = buf[i].distance,
                .point = buf[i].point,
                .normal = buf[i].normal,
            };
        }
        return .{ .count = count, .truncated = truncated };
    }

    fn copyOverlapHits(buf: []const c.JoltOverlapHit, count: usize, truncated: bool, out_hits: []physics.OverlapHit) physics.OverlapResult {
        const n = @min(count, out_hits.len);
        for (0..n) |i| {
            out_hits[i] = .{
                .entity = @bitCast(buf[i].entity),
                .collider_entity = @bitCast(buf[i].collider_entity),
            };
        }
        return .{ .count = n, .truncated = truncated };
    }

    pub fn overlapSphere(
        self: *JoltBackend,
        center: [3]f32,
        radius: f32,
        filter: physics.QueryFilter,
        out_hits: []physics.OverlapHit,
    ) physics.OverlapResult {
        var pbox: PredicateBox = undefined;
        const cf = queryFilterToC(filter, &pbox);
        var stack_buf: [256]c.JoltOverlapHit = undefined;
        var heap_buf: ?[]c.JoltOverlapHit = null;
        defer if (heap_buf) |hb| std.heap.c_allocator.free(hb);
        const buf: []c.JoltOverlapHit = if (out_hits.len <= stack_buf.len)
            stack_buf[0..out_hits.len]
        else blk: {
            heap_buf = std.heap.c_allocator.alloc(c.JoltOverlapHit, out_hits.len) catch return .{ .count = 0, .truncated = true };
            break :blk heap_buf.?;
        };
        var truncated: bool = false;
        const count = c.jolt_world_overlap_sphere(self.world, &center, radius, &cf, buf.ptr, buf.len, &truncated);
        return copyOverlapHits(buf, count, truncated, out_hits);
    }

    pub fn overlapBox(
        self: *JoltBackend,
        center: [3]f32,
        half_extents: [3]f32,
        rotation: [4]f32,
        filter: physics.QueryFilter,
        out_hits: []physics.OverlapHit,
    ) physics.OverlapResult {
        var pbox: PredicateBox = undefined;
        const cf = queryFilterToC(filter, &pbox);
        var stack_buf: [256]c.JoltOverlapHit = undefined;
        var heap_buf: ?[]c.JoltOverlapHit = null;
        defer if (heap_buf) |hb| std.heap.c_allocator.free(hb);
        const buf: []c.JoltOverlapHit = if (out_hits.len <= stack_buf.len)
            stack_buf[0..out_hits.len]
        else blk: {
            heap_buf = std.heap.c_allocator.alloc(c.JoltOverlapHit, out_hits.len) catch return .{ .count = 0, .truncated = true };
            break :blk heap_buf.?;
        };
        var truncated: bool = false;
        const count = c.jolt_world_overlap_box(self.world, &center, &half_extents, &rotation, &cf, buf.ptr, buf.len, &truncated);
        return copyOverlapHits(buf, count, truncated, out_hits);
    }

    pub fn overlapCapsule(
        self: *JoltBackend,
        center: [3]f32,
        radius: f32,
        half_height: f32,
        rotation: [4]f32,
        filter: physics.QueryFilter,
        out_hits: []physics.OverlapHit,
    ) physics.OverlapResult {
        var pbox: PredicateBox = undefined;
        const cf = queryFilterToC(filter, &pbox);
        var stack_buf: [256]c.JoltOverlapHit = undefined;
        var heap_buf: ?[]c.JoltOverlapHit = null;
        defer if (heap_buf) |hb| std.heap.c_allocator.free(hb);
        const buf: []c.JoltOverlapHit = if (out_hits.len <= stack_buf.len)
            stack_buf[0..out_hits.len]
        else blk: {
            heap_buf = std.heap.c_allocator.alloc(c.JoltOverlapHit, out_hits.len) catch return .{ .count = 0, .truncated = true };
            break :blk heap_buf.?;
        };
        var truncated: bool = false;
        const count = c.jolt_world_overlap_capsule(self.world, &center, radius, half_height, &rotation, &cf, buf.ptr, buf.len, &truncated);
        return copyOverlapHits(buf, count, truncated, out_hits);
    }

    pub fn overlapShape(
        self: *JoltBackend,
        desc: physics.OverlapShapeDesc,
        out_hits: []physics.OverlapHit,
    ) physics.OverlapResult {
        var pbox: PredicateBox = undefined;
        const cf = queryFilterToC(desc.filter, &pbox);
        const cs = shapeToC(desc.shape);
        var stack_buf: [256]c.JoltOverlapHit = undefined;
        var heap_buf: ?[]c.JoltOverlapHit = null;
        defer if (heap_buf) |hb| std.heap.c_allocator.free(hb);
        const buf: []c.JoltOverlapHit = if (out_hits.len <= stack_buf.len)
            stack_buf[0..out_hits.len]
        else blk: {
            heap_buf = std.heap.c_allocator.alloc(c.JoltOverlapHit, out_hits.len) catch return .{ .count = 0, .truncated = true };
            break :blk heap_buf.?;
        };
        var truncated: bool = false;
        const count = c.jolt_world_overlap_shape(self.world, &cs, &desc.position, &desc.rotation, &cf, buf.ptr, buf.len, &truncated);
        return copyOverlapHits(buf, count, truncated, out_hits);
    }

    pub fn closestPoint(
        self: *JoltBackend,
        point: [3]f32,
        max_distance: f32,
        filter: physics.QueryFilter,
    ) ?physics.ClosestPointResult {
        var pbox: PredicateBox = undefined;
        const cf = queryFilterToC(filter, &pbox);
        var res: c.JoltClosestPointResult = undefined;
        if (!c.jolt_world_closest_point(self.world, &point, max_distance, &cf, &res)) return null;
        return .{
            .entity = @bitCast(res.entity),
            .collider_entity = @bitCast(res.collider_entity),
            .point = res.point,
            .normal = res.normal,
            .distance = res.distance,
            .is_inside = res.is_inside,
        };
    }

    pub fn intersects(
        self: *JoltBackend,
        shape: physics.ColliderShape,
        transform: physics.ShapeTransform,
        filter: physics.QueryFilter,
    ) bool {
        var pbox: PredicateBox = undefined;
        const cf = queryFilterToC(filter, &pbox);
        const cs = shapeToC(shape);
        return c.jolt_world_intersects(self.world, &cs, &transform.position, &transform.rotation, &cf);
    }

    pub fn createJoint(self: *JoltBackend, body_a_id: u64, body_b_id: u64, joint: physics.Joint) !u64 {
        const jd = jointToC(joint);
        const jid = c.jolt_world_create_joint(self.world, body_a_id, body_b_id, &jd);
        if (jid == 0) return error.BackendFailed;
        return jid;
    }

    pub fn destroyJoint(self: *JoltBackend, joint_id: u64) void {
        c.jolt_world_destroy_joint(self.world, joint_id);
    }

    pub fn updateJoint(self: *JoltBackend, joint_id: u64, joint: physics.Joint) anyerror!void {
        const jd = jointToC(joint);
        if (!c.jolt_world_update_joint(self.world, joint_id, &jd)) {
            return error.BackendFailed;
        }
    }

    pub fn isJointBroken(self: *const JoltBackend, joint_id: u64) ?bool {
        var broken: bool = false;
        if (!c.jolt_world_is_joint_broken(self.world, joint_id, &broken)) return null;
        return broken;
    }

    pub fn drainEvents(self: *JoltBackend, out_events: []physics.CollisionEvent) usize {
        if (out_events.len == 0) return 0;
        var stack_buf: [256]c.JoltCollisionEvent = undefined;
        var heap_buf: ?[]c.JoltCollisionEvent = null;
        defer if (heap_buf) |hb| std.heap.c_allocator.free(hb);
        const buf: []c.JoltCollisionEvent = if (out_events.len <= stack_buf.len)
            stack_buf[0..out_events.len]
        else blk: {
            heap_buf = std.heap.c_allocator.alloc(c.JoltCollisionEvent, out_events.len) catch return 0;
            break :blk heap_buf.?;
        };
        const n = c.jolt_world_drain_events(self.world, buf.ptr, buf.len);
        for (0..n) |i| {
            out_events[i] = .{
                .entity_a = @bitCast(buf[i].entity_a),
                .entity_b = @bitCast(buf[i].entity_b),
                .collider_entity_a = @bitCast(buf[i].collider_entity_a),
                .collider_entity_b = @bitCast(buf[i].collider_entity_b),
                .phase = @enumFromInt(buf[i].phase),
                .normal = buf[i].normal,
                .point = buf[i].point,
                .penetration_depth = buf[i].penetration_depth,
                .relative_velocity = buf[i].relative_velocity,
                .impulse = buf[i].impulse,
                .has_impulse = buf[i].has_impulse,
                .is_sensor = buf[i].is_sensor,
                .kind = @enumFromInt(buf[i].kind),
            };
        }
        return n;
    }

    pub fn clearEvents(self: *JoltBackend) usize {
        return c.jolt_world_clear_events(self.world);
    }

    fn cHookFilter(raw_ctx: ?*anyopaque, ent_a: u64, ent_b: u64) callconv(.c) bool {
        const self: *const JoltBackend = @ptrCast(@alignCast(raw_ctx orelse return true));
        if (self.hooks.filter_contact) |f| {
            if (self.hooks.context) |hctx| {
                return f(hctx, @bitCast(ent_a), @bitCast(ent_b));
            }
        }
        return true;
    }

    fn cHookModify(raw_ctx: ?*anyopaque, ent_a: u64, ent_b: u64, normal: *[3]f32) callconv(.c) void {
        const self: *const JoltBackend = @ptrCast(@alignCast(raw_ctx orelse return));
        if (self.hooks.modify_contact) |f| {
            if (self.hooks.context) |hctx| {
                f(hctx, @bitCast(ent_a), @bitCast(ent_b), normal);
            }
        }
    }

    fn cHookModifySettings(raw_ctx: ?*anyopaque, cinfo: *const c.JoltContactModInfo, csettings: *c.JoltContactSettings) callconv(.c) void {
        const self: *const JoltBackend = @ptrCast(@alignCast(raw_ctx orelse return));
        if (self.hooks.modify_contact_settings) |f| {
            if (self.hooks.context) |hctx| {
                const info = physics.ContactModInfo{
                    .entity_a = @bitCast(cinfo.entity_a),
                    .entity_b = @bitCast(cinfo.entity_b),
                    .collider_entity_a = @bitCast(cinfo.collider_entity_a),
                    .collider_entity_b = @bitCast(cinfo.collider_entity_b),
                    .point = cinfo.point,
                    .normal = cinfo.normal,
                    .penetration_depth = cinfo.penetration_depth,
                    .is_sensor = cinfo.is_sensor,
                };
                var settings = physics.ContactSettings{
                    .friction = csettings.friction,
                    .restitution = csettings.restitution,
                    .surface_velocity = csettings.surface_velocity,
                    .mass_scale_a = csettings.mass_scale_a,
                    .mass_scale_b = csettings.mass_scale_b,
                    .is_sensor = csettings.is_sensor,
                    .enabled = csettings.enabled,
                };
                f(hctx, &info, &settings);
                csettings.friction = settings.friction;
                csettings.restitution = settings.restitution;
                csettings.surface_velocity = settings.surface_velocity;
                csettings.mass_scale_a = settings.mass_scale_a;
                csettings.mass_scale_b = settings.mass_scale_b;
                csettings.is_sensor = settings.is_sensor;
                csettings.enabled = settings.enabled;
            }
        }
    }

    pub fn setHooks(self: *JoltBackend, hooks: physics.PhysicsHooks) void {
        self.hooks = hooks;
        const ch = c.JoltPhysicsHooks{
            .filter_contact = if (hooks.filter_contact != null) cHookFilter else null,
            .modify_contact = if (hooks.modify_contact != null) cHookModify else null,
            .modify_contact_settings = if (hooks.modify_contact_settings != null) cHookModifySettings else null,
            .context = self,
        };
        c.jolt_world_set_hooks(self.world, &ch);
    }

    pub fn debugDraw(self: *const JoltBackend, out_lines: []physics.DebugLine) usize {
        if (out_lines.len == 0) return 0;
        var stack_buf: [512]c.JoltDebugLine = undefined;
        var heap_buf: ?[]c.JoltDebugLine = null;
        defer if (heap_buf) |hb| std.heap.c_allocator.free(hb);
        const buf: []c.JoltDebugLine = if (out_lines.len <= stack_buf.len)
            stack_buf[0..out_lines.len]
        else blk: {
            heap_buf = std.heap.c_allocator.alloc(c.JoltDebugLine, out_lines.len) catch return 0;
            break :blk heap_buf.?;
        };
        const n = c.jolt_world_debug_draw(self.world, buf.ptr, buf.len);
        for (0..n) |i| {
            out_lines[i] = .{
                .start = buf[i].start,
                .end = buf[i].end,
                .color = buf[i].color,
            };
        }
        return n;
    }

    // -------------------------------------------------------------------------
    // PhysicsBackendVTable callbacks
    // -------------------------------------------------------------------------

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

    fn cbCreateCollider(ctx: *anyopaque, body_id: u64, desc: physics.ColliderDesc) anyerror!u64 {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.createCollider(body_id, desc);
    }

    fn cbDestroyCollider(ctx: *anyopaque, collider_id: u64) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.destroyCollider(collider_id);
    }

    fn cbUpdateCollider(ctx: *anyopaque, collider_id: u64, update: physics.ColliderUpdate) anyerror!void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        try self.updateCollider(collider_id, update);
    }

    fn cbCreateShape(ctx: *anyopaque, desc: physics.ShapeAssetDesc) anyerror!u64 {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.createShape(desc);
    }

    fn cbDestroyShape(ctx: *anyopaque, shape_id: u64) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.destroyShape(shape_id);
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

    fn cbApplyForceAtPoint(ctx: *anyopaque, body_id: u64, force: [3]f32, point: [3]f32) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.applyForceAtPoint(body_id, force, point);
    }

    fn cbApplyImpulseAtPoint(ctx: *anyopaque, body_id: u64, impulse: [3]f32, point: [3]f32) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.applyImpulseAtPoint(body_id, impulse, point);
    }

    fn cbApplyTorque(ctx: *anyopaque, body_id: u64, torque: [3]f32) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.applyTorque(body_id, torque);
    }

    fn cbGetPointVelocity(ctx: *anyopaque, body_id: u64, point: [3]f32) ?[3]f32 {
        const self: *const JoltBackend = @ptrCast(@alignCast(ctx));
        return self.getPointVelocity(body_id, point);
    }

    fn cbSetMassProperties(ctx: *anyopaque, body_id: u64, mass_props: physics.MassProperties) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.setMassProperties(body_id, mass_props);
    }

    fn cbSleep(ctx: *anyopaque, body_id: u64) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.sleep(body_id);
    }

    fn cbWakeUp(ctx: *anyopaque, body_id: u64) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.wakeUp(body_id);
    }

    fn cbIsSleeping(ctx: *anyopaque, body_id: u64) ?bool {
        const self: *const JoltBackend = @ptrCast(@alignCast(ctx));
        return self.isSleeping(body_id);
    }

    fn cbGetBodyBounds(ctx: *anyopaque, body_id: u64) ?physics.Aabb {
        const self: *const JoltBackend = @ptrCast(@alignCast(ctx));
        return self.getBodyBounds(body_id);
    }

    fn cbSetBodyEnabled(ctx: *anyopaque, body_id: u64, enabled: bool) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.setBodyEnabled(body_id, enabled);
    }

    fn cbGetBodyState(ctx: *anyopaque, body_id: u64) ?physics.BodyState {
        const self: *const JoltBackend = @ptrCast(@alignCast(ctx));
        return self.getBodyState(body_id);
    }

    fn cbStep(ctx: *anyopaque, dt: f32, gravity: [3]f32) anyerror!void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        try self.step(dt, gravity);
    }

    fn cbRaycast(ctx: *anyopaque, desc: physics.RaycastDesc) ?physics.RaycastHit {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.raycast(desc);
    }

    fn cbRaycastAll(ctx: *anyopaque, desc: physics.RaycastDesc, out_hits: []physics.RaycastHit) physics.RaycastAllResult {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.raycastAll(desc, out_hits);
    }

    fn cbShapeCast(ctx: *anyopaque, desc: physics.ShapeCastDesc) ?physics.ShapeCastHit {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.shapeCast(desc);
    }

    fn cbShapeCastAll(ctx: *anyopaque, desc: physics.ShapeCastDesc, out_hits: []physics.ShapeCastHit) physics.ShapeCastAllResult {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.shapeCastAll(desc, out_hits);
    }

    fn cbOverlapSphere(ctx: *anyopaque, center: [3]f32, radius: f32, filter: physics.QueryFilter, out_hits: []physics.OverlapHit) physics.OverlapResult {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.overlapSphere(center, radius, filter, out_hits);
    }

    fn cbOverlapBox(ctx: *anyopaque, center: [3]f32, half_extents: [3]f32, rotation: [4]f32, filter: physics.QueryFilter, out_hits: []physics.OverlapHit) physics.OverlapResult {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.overlapBox(center, half_extents, rotation, filter, out_hits);
    }

    fn cbOverlapCapsule(ctx: *anyopaque, center: [3]f32, radius: f32, half_height: f32, rotation: [4]f32, filter: physics.QueryFilter, out_hits: []physics.OverlapHit) physics.OverlapResult {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.overlapCapsule(center, radius, half_height, rotation, filter, out_hits);
    }

    fn cbOverlapShape(ctx: *anyopaque, desc: physics.OverlapShapeDesc, out_hits: []physics.OverlapHit) physics.OverlapResult {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.overlapShape(desc, out_hits);
    }

    fn cbClosestPoint(ctx: *anyopaque, point: [3]f32, max_distance: f32, filter: physics.QueryFilter) ?physics.ClosestPointResult {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.closestPoint(point, max_distance, filter);
    }

    fn cbIntersects(ctx: *anyopaque, shape: physics.ColliderShape, transform: physics.ShapeTransform, filter: physics.QueryFilter) bool {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.intersects(shape, transform, filter);
    }

    fn cbCreateJoint(ctx: *anyopaque, body_a_id: u64, body_b_id: u64, joint: physics.Joint) anyerror!u64 {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.createJoint(body_a_id, body_b_id, joint);
    }

    fn cbDestroyJoint(ctx: *anyopaque, joint_id: u64) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.destroyJoint(joint_id);
    }

    fn cbUpdateJoint(ctx: *anyopaque, joint_id: u64, joint: physics.Joint) anyerror!void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        try self.updateJoint(joint_id, joint);
    }

    fn cbIsJointBroken(ctx: *anyopaque, joint_id: u64) ?bool {
        const self: *const JoltBackend = @ptrCast(@alignCast(ctx));
        return self.isJointBroken(joint_id);
    }

    fn cbDrainEvents(ctx: *anyopaque, out_events: []physics.CollisionEvent) usize {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.drainEvents(out_events);
    }

    fn cbClearEvents(ctx: *anyopaque) usize {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        return self.clearEvents();
    }

    fn cbSetHooks(ctx: *anyopaque, hooks: physics.PhysicsHooks) void {
        const self: *JoltBackend = @ptrCast(@alignCast(ctx));
        self.setHooks(hooks);
    }

    fn cbDebugDraw(ctx: *anyopaque, out_lines: []physics.DebugLine) usize {
        const self: *const JoltBackend = @ptrCast(@alignCast(ctx));
        return self.debugDraw(out_lines);
    }

    const backend_vtable = physics.PhysicsBackendVTable{
        .capabilities = cbCapabilities,
        .create_body = cbCreateBody,
        .destroy_body = cbDestroyBody,
        .update_body = cbUpdateBody,
        .create_collider = cbCreateCollider,
        .destroy_collider = cbDestroyCollider,
        .update_collider = cbUpdateCollider,
        .create_shape = cbCreateShape,
        .destroy_shape = cbDestroyShape,
        .set_pose = cbSetPose,
        .set_kinematic_target = cbSetKinematicTarget,
        .get_pose = cbGetPose,
        .set_velocity = cbSetVelocity,
        .get_velocity = cbGetVelocity,
        .apply_force = cbApplyForce,
        .apply_impulse = cbApplyImpulse,
        .apply_force_at_point = cbApplyForceAtPoint,
        .apply_impulse_at_point = cbApplyImpulseAtPoint,
        .apply_torque = cbApplyTorque,
        .get_point_velocity = cbGetPointVelocity,
        .set_mass_properties = cbSetMassProperties,
        .sleep = cbSleep,
        .wake_up = cbWakeUp,
        .is_sleeping = cbIsSleeping,
        .get_body_bounds = cbGetBodyBounds,
        .set_body_enabled = cbSetBodyEnabled,
        .get_body_state = cbGetBodyState,
        .step = cbStep,
        .raycast = cbRaycast,
        .raycast_all = cbRaycastAll,
        .shape_cast = cbShapeCast,
        .shape_cast_all = cbShapeCastAll,
        .overlap_sphere = cbOverlapSphere,
        .overlap_box = cbOverlapBox,
        .overlap_capsule = cbOverlapCapsule,
        .overlap_shape = cbOverlapShape,
        .closest_point = cbClosestPoint,
        .intersects = cbIntersects,
        .create_joint = cbCreateJoint,
        .destroy_joint = cbDestroyJoint,
        .update_joint = cbUpdateJoint,
        .is_joint_broken = cbIsJointBroken,
        .drain_events = cbDrainEvents,
        .clear_events = cbClearEvents,
        .set_hooks = cbSetHooks,
        .debug_draw = cbDebugDraw,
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
            .version = "0.3.0",
            .required_capabilities = &.{"engine.physics/1"},
        },
        .build = buildModule,
        .rollback = stopModule,
        .stop = stopModule,
    };
}
