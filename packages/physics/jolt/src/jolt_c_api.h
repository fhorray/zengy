#ifndef ZENGY_JOLT_C_API_H
#define ZENGY_JOLT_C_API_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct JoltWorld JoltWorld;

// shape_kind: 0 = box (half_x, half_y, half_z), 1 = sphere (radius), 2 = capsule (radius, half_height),
//             3 = cylinder (radius, half_height), 4 = asset (asset_id)
typedef struct JoltShapeDesc {
    uint8_t kind;
    float dim0;
    float dim1;
    float dim2;
    uint64_t asset_id;
} JoltShapeDesc;

typedef struct JoltCompoundChildDesc {
    JoltShapeDesc shape;
    float local_translation[3];
    float local_rotation[4];
} JoltCompoundChildDesc;

typedef bool (*JoltQueryPredicateFn)(void *ctx, uint64_t body_entity, uint64_t collider_entity);

typedef struct JoltQueryFilter {
    uint64_t exclude_entity;
    bool has_exclude_entity;
    uint64_t exclude_collider;
    bool has_exclude_collider;
    uint32_t layers;
    bool include_sensors;
    bool include_dynamic;
    bool include_static;
    bool include_kinematic;
    JoltQueryPredicateFn predicate;
    void *predicate_ctx;
} JoltQueryFilter;

typedef struct JoltRaycastHit {
    uint64_t entity;
    uint64_t collider_entity;
    float distance;
    float point[3];
    float normal[3];
} JoltRaycastHit;

typedef struct JoltOverlapHit {
    uint64_t entity;
    uint64_t collider_entity;
} JoltOverlapHit;

typedef struct JoltClosestPointResult {
    uint64_t entity;
    uint64_t collider_entity;
    float point[3];
    float normal[3];
    float distance;
    bool is_inside;
} JoltClosestPointResult;

typedef struct JoltBodyState {
    float pos[3];
    float rot[4];
    float linear_vel[3];
    float angular_vel[3];
    bool is_sleeping;
    bool is_enabled;
} JoltBodyState;

typedef struct JoltCollisionEvent {
    uint64_t entity_a;
    uint64_t entity_b;
    uint64_t collider_entity_a;
    uint64_t collider_entity_b;
    uint8_t phase; // 0 = started, 1 = ended
    uint8_t kind;  // 0 = contact, 1 = sleep, 2 = wake, 3 = joint_broken
    bool is_sensor;
    bool has_impulse;
    float normal[3];
    float point[3];
    float penetration_depth;
    float relative_velocity[3];
    float impulse;
} JoltCollisionEvent;

typedef struct JoltContactModInfo {
    uint64_t entity_a;
    uint64_t entity_b;
    uint64_t collider_entity_a;
    uint64_t collider_entity_b;
    float point[3];
    float normal[3];
    float penetration_depth;
    bool is_sensor;
} JoltContactModInfo;

typedef struct JoltContactSettings {
    float friction;
    float restitution;
    float surface_velocity[3];
    float mass_scale_a;
    float mass_scale_b;
    bool is_sensor;
    bool enabled;
} JoltContactSettings;

typedef bool (*JoltFilterContactFn)(void *ctx, uint64_t entity_a, uint64_t entity_b);
typedef void (*JoltModifyContactFn)(void *ctx, uint64_t entity_a, uint64_t entity_b, float normal[3]);
typedef void (*JoltModifyContactSettingsFn)(void *ctx, const JoltContactModInfo *info, JoltContactSettings *settings);

typedef struct JoltPhysicsHooks {
    JoltFilterContactFn filter_contact;
    JoltModifyContactFn modify_contact;
    JoltModifyContactSettingsFn modify_contact_settings;
    void *context;
} JoltPhysicsHooks;

// joint_kind: 0 = fixed, 1 = hinge, 2 = slider, 3 = ball, 4 = distance
typedef struct JoltJointDesc {
    uint8_t kind;
    bool collide_connected;
    bool has_break_force;
    float break_force;
    bool has_break_torque;
    float break_torque;

    float anchor_a[3];
    float anchor_b[3];
    float rot_a[4];
    float rot_b[4];
    float axis_a[3];
    float axis_b[3];

    bool has_limits;
    float limit_min;
    float limit_max;
    float limit_stiffness;
    float limit_damping;

    bool has_motor;
    bool motor_enabled;
    float motor_target_velocity;
    float motor_target_position;
    float motor_max_force;
    float motor_stiffness;
    float motor_damping;

    bool has_cone_limit;
    float cone_limit_angle;

    float min_distance;
    float max_distance;
    float distance_stiffness;
    float distance_damping;
} JoltJointDesc;

typedef struct JoltDebugLine {
    float start[3];
    float end[3];
    float color[4];
} JoltDebugLine;

typedef struct JoltCharacterDesc {
    JoltShapeDesc shape;
    float position[3];
    float rotation[4];
    float up[3];
    float mass;
    float max_strength;
    float max_slope_angle_rad;
    float character_padding;
    float predictive_contact_distance;
    float penetration_recovery_speed;
    float shape_offset[3];
    bool create_inner_body;
    uint64_t entity_u64;
    uint32_t layer_memberships;
    uint32_t layer_filters;
} JoltCharacterDesc;

typedef struct JoltCharacterUpdateSettings {
    float stick_to_floor_step_down[3];
    float walk_stairs_step_up[3];
    float walk_stairs_min_step_forward;
    float walk_stairs_step_forward_test;
    float walk_stairs_cos_angle_forward_contact;
    float walk_stairs_step_down_extra[3];
} JoltCharacterUpdateSettings;

typedef struct JoltCharacterContactInfo {
    uint64_t entity;
    uint64_t collider_entity;
    float position[3];
    float linear_velocity[3];
    float contact_normal[3];
    float surface_normal[3];
    float distance;
    bool is_sensor;
    bool had_collision;
    bool can_push_character;
} JoltCharacterContactInfo;

// World lifecycle
JoltWorld *jolt_world_create(void);
JoltWorld *jolt_world_create_ex(
    uint32_t max_bodies,
    uint32_t max_body_pairs,
    uint32_t max_contact_constraints,
    uint32_t worker_threads,
    size_t temp_memory_bytes
);
void jolt_world_destroy(JoltWorld *world);

// Shape assets
uint64_t jolt_world_create_convex_hull(JoltWorld *world, const float *points_xyz, size_t point_count);
uint64_t jolt_world_create_triangle_mesh(
    JoltWorld *world,
    const float *vertices_xyz,
    size_t vertex_count,
    const uint32_t *indices,
    size_t index_count
);
uint64_t jolt_world_create_heightfield(
    JoltWorld *world,
    uint32_t rows,
    uint32_t cols,
    const float *heights,
    const float scale[3]
);
uint64_t jolt_world_create_compound_shape(
    JoltWorld *world,
    const JoltCompoundChildDesc *children,
    size_t child_count
);
void jolt_world_destroy_shape(JoltWorld *world, uint64_t shape_id);

// Rigid bodies
// body_type: 0 = dynamic, 1 = static, 2 = kinematic
uint64_t jolt_world_create_body(
    JoltWorld *world,
    uint64_t entity_u64,
    const float pos[3],
    const float rot_quat[4],
    uint8_t body_type,
    float mass,
    const float center_of_mass[3],
    bool has_inertia_diagonal,
    const float inertia_diagonal[3],
    float linear_damping,
    float angular_damping,
    float gravity_scale,
    uint8_t lock_axes_mask,
    bool lock_rotation,
    bool can_sleep,
    bool start_asleep,
    bool ccd,
    bool has_initial_collider,
    const JoltShapeDesc *initial_shape,
    const float local_pos[3],
    const float local_rot[4],
    float friction,
    float restitution,
    bool is_sensor,
    uint32_t layer_memberships,
    uint32_t layer_filters
);

void jolt_world_destroy_body(JoltWorld *world, uint64_t body_handle);
void jolt_world_update_body(
    JoltWorld *world,
    uint64_t body_handle,
    uint8_t body_type,
    float mass,
    const float center_of_mass[3],
    bool has_inertia_diagonal,
    const float inertia_diagonal[3],
    float linear_damping,
    float angular_damping,
    float gravity_scale,
    uint8_t lock_axes_mask,
    bool can_sleep,
    bool ccd
);

// Colliders
uint64_t jolt_world_create_collider(
    JoltWorld *world,
    uint64_t body_handle,
    uint64_t collider_entity_u64,
    const JoltShapeDesc *shape,
    const float local_pos[3],
    const float local_rot[4],
    float friction,
    float restitution,
    bool is_sensor,
    uint32_t layer_memberships,
    uint32_t layer_filters
);
void jolt_world_destroy_collider(JoltWorld *world, uint64_t collider_id);
bool jolt_world_update_collider(
    JoltWorld *world,
    uint64_t collider_id,
    bool has_shape,
    const JoltShapeDesc *shape,
    const float local_pos[3],
    const float local_rot[4],
    float friction,
    float restitution,
    bool is_sensor,
    uint32_t layer_memberships,
    uint32_t layer_filters
);

// Pose, velocity, forces, sleep, state
void jolt_world_set_transform(JoltWorld *world, uint64_t body_handle, const float pos[3], const float rot_quat[4]);
void jolt_world_move_kinematic(JoltWorld *world, uint64_t body_handle, const float pos[3], const float rot_quat[4], float dt);
bool jolt_world_get_transform(JoltWorld *world, uint64_t body_handle, float out_pos[3], float out_quat[4]);

void jolt_world_set_velocity(JoltWorld *world, uint64_t body_handle, const float vel[3], const float ang_vel[3]);
bool jolt_world_get_velocity(JoltWorld *world, uint64_t body_handle, float out_vel[3], float out_ang_vel[3]);

void jolt_world_apply_force(JoltWorld *world, uint64_t body_handle, const float force[3], const float torque[3]);
void jolt_world_apply_impulse(JoltWorld *world, uint64_t body_handle, const float impulse[3], const float angular_impulse[3]);
void jolt_world_apply_force_at_point(JoltWorld *world, uint64_t body_handle, const float force[3], const float point[3]);
void jolt_world_apply_impulse_at_point(JoltWorld *world, uint64_t body_handle, const float impulse[3], const float point[3]);
void jolt_world_apply_torque(JoltWorld *world, uint64_t body_handle, const float torque[3]);
bool jolt_world_get_point_velocity(JoltWorld *world, uint64_t body_handle, const float point[3], float out_vel[3]);
void jolt_world_set_mass_properties(
    JoltWorld *world,
    uint64_t body_handle,
    float mass,
    const float center_of_mass[3],
    bool has_inertia_diagonal,
    const float inertia_diagonal[3]
);
void jolt_world_sleep(JoltWorld *world, uint64_t body_handle);
void jolt_world_wake_up(JoltWorld *world, uint64_t body_handle);
bool jolt_world_is_sleeping(JoltWorld *world, uint64_t body_handle, bool *out_sleeping);
bool jolt_world_get_body_bounds(JoltWorld *world, uint64_t body_handle, float out_min[3], float out_max[3]);
void jolt_world_set_body_enabled(JoltWorld *world, uint64_t body_handle, bool enabled);
bool jolt_world_get_body_state(JoltWorld *world, uint64_t body_handle, JoltBodyState *out_state);

// Simulation step
bool jolt_world_step(JoltWorld *world, float dt, const float gravity[3]);

// Spatial queries
bool jolt_world_raycast(
    JoltWorld *world,
    const float origin[3],
    const float dir[3],
    float max_distance,
    const JoltQueryFilter *filter,
    JoltRaycastHit *out_hit
);
size_t jolt_world_raycast_all(
    JoltWorld *world,
    const float origin[3],
    const float dir[3],
    float max_distance,
    const JoltQueryFilter *filter,
    JoltRaycastHit *out_hits,
    size_t out_cap,
    bool *out_truncated
);
bool jolt_world_shape_cast(
    JoltWorld *world,
    const JoltShapeDesc *shape,
    const float origin[3],
    const float rotation[4],
    const float dir[3],
    float max_distance,
    const JoltQueryFilter *filter,
    JoltRaycastHit *out_hit
);
size_t jolt_world_shape_cast_all(
    JoltWorld *world,
    const JoltShapeDesc *shape,
    const float origin[3],
    const float rotation[4],
    const float dir[3],
    float max_distance,
    const JoltQueryFilter *filter,
    JoltRaycastHit *out_hits,
    size_t out_cap,
    bool *out_truncated
);
size_t jolt_world_overlap_sphere(
    JoltWorld *world,
    const float center[3],
    float radius,
    const JoltQueryFilter *filter,
    JoltOverlapHit *out_hits,
    size_t out_cap,
    bool *out_truncated
);
size_t jolt_world_overlap_box(
    JoltWorld *world,
    const float center[3],
    const float half_extents[3],
    const float rotation[4],
    const JoltQueryFilter *filter,
    JoltOverlapHit *out_hits,
    size_t out_cap,
    bool *out_truncated
);
size_t jolt_world_overlap_capsule(
    JoltWorld *world,
    const float center[3],
    float radius,
    float half_height,
    const float rotation[4],
    const JoltQueryFilter *filter,
    JoltOverlapHit *out_hits,
    size_t out_cap,
    bool *out_truncated
);
size_t jolt_world_overlap_shape(
    JoltWorld *world,
    const JoltShapeDesc *shape,
    const float position[3],
    const float rotation[4],
    const JoltQueryFilter *filter,
    JoltOverlapHit *out_hits,
    size_t out_cap,
    bool *out_truncated
);
bool jolt_world_closest_point(
    JoltWorld *world,
    const float point[3],
    float max_distance,
    const JoltQueryFilter *filter,
    JoltClosestPointResult *out_result
);
bool jolt_world_intersects(
    JoltWorld *world,
    const JoltShapeDesc *shape,
    const float position[3],
    const float rotation[4],
    const JoltQueryFilter *filter
);

// Events & contact hooks
size_t jolt_world_drain_events(JoltWorld *world, JoltCollisionEvent *out_events, size_t out_cap);
size_t jolt_world_clear_events(JoltWorld *world);
void jolt_world_set_hooks(JoltWorld *world, const JoltPhysicsHooks *hooks);

// Joints
uint64_t jolt_world_create_joint(JoltWorld *world, uint64_t body_a_handle, uint64_t body_b_handle, const JoltJointDesc *desc);
void jolt_world_destroy_joint(JoltWorld *world, uint64_t joint_id);
bool jolt_world_update_joint(JoltWorld *world, uint64_t joint_id, const JoltJointDesc *desc);
bool jolt_world_is_joint_broken(JoltWorld *world, uint64_t joint_id, bool *out_broken);

// Debug draw
size_t jolt_world_debug_draw(JoltWorld *world, JoltDebugLine *out_lines, size_t out_cap);

// CharacterVirtual controller
uint64_t jolt_character_create(JoltWorld *world, const JoltCharacterDesc *desc);
void jolt_character_destroy(JoltWorld *world, uint64_t char_id);
void jolt_character_update(JoltWorld *world, uint64_t char_id, float dt, const float gravity[3], const JoltCharacterUpdateSettings *settings);
void jolt_character_set_position(JoltWorld *world, uint64_t char_id, const float pos[3]);
bool jolt_character_get_position(JoltWorld *world, uint64_t char_id, float out_pos[3]);
void jolt_character_set_rotation(JoltWorld *world, uint64_t char_id, const float rot[4]);
bool jolt_character_get_rotation(JoltWorld *world, uint64_t char_id, float out_rot[4]);
void jolt_character_set_linear_velocity(JoltWorld *world, uint64_t char_id, const float vel[3]);
bool jolt_character_get_linear_velocity(JoltWorld *world, uint64_t char_id, float out_vel[3]);
uint8_t jolt_character_get_ground_state(JoltWorld *world, uint64_t char_id);
bool jolt_character_get_ground_normal(JoltWorld *world, uint64_t char_id, float out_normal[3]);
bool jolt_character_get_ground_position(JoltWorld *world, uint64_t char_id, float out_pos[3]);
bool jolt_character_get_ground_velocity(JoltWorld *world, uint64_t char_id, float out_vel[3]);
uint64_t jolt_character_get_ground_entity(JoltWorld *world, uint64_t char_id);
bool jolt_character_set_shape(JoltWorld *world, uint64_t char_id, const JoltShapeDesc *shape, float max_penetration_depth);
size_t jolt_character_get_contact_count(JoltWorld *world, uint64_t char_id);
bool jolt_character_get_contact(JoltWorld *world, uint64_t char_id, size_t index, JoltCharacterContactInfo *out_info);

#ifdef __cplusplus
}
#endif

#endif // ZENGY_JOLT_C_API_H
