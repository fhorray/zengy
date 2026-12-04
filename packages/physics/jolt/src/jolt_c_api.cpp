#include "jolt_c_api.h"

#include <Jolt/Jolt.h>
#include <Jolt/RegisterTypes.h>
#include <Jolt/Core/Factory.h>
#include <Jolt/Core/TempAllocator.h>
#include <Jolt/Core/JobSystemThreadPool.h>
#include <Jolt/Physics/PhysicsSettings.h>
#include <Jolt/Physics/PhysicsSystem.h>
#include <Jolt/Physics/Collision/Shape/BoxShape.h>
#include <Jolt/Physics/Collision/Shape/SphereShape.h>
#include <Jolt/Physics/Collision/Shape/CapsuleShape.h>
#include <Jolt/Physics/Collision/Shape/RotatedTranslatedShape.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Body/BodyFilter.h>
#include <Jolt/Physics/Body/BodyLock.h>
#include <Jolt/Physics/Collision/ContactListener.h>

#include <algorithm>
#include <cmath>
#include <mutex>
#include <thread>
#include <unordered_map>

JPH_SUPPRESS_WARNINGS

using namespace JPH;

namespace {

namespace Layers {
    static constexpr ObjectLayer NON_MOVING = 0;
    static constexpr ObjectLayer MOVING = 1;
    static constexpr ObjectLayer NUM_LAYERS = 2;
}

class ObjectLayerPairFilterImpl final : public ObjectLayerPairFilter {
public:
    bool ShouldCollide(ObjectLayer inObject1, ObjectLayer inObject2) const override {
        switch (inObject1) {
        case Layers::NON_MOVING:
            return inObject2 == Layers::MOVING;
        case Layers::MOVING:
            return true;
        default:
            return false;
        }
    }
};

namespace BroadPhaseLayers {
    static constexpr BroadPhaseLayer NON_MOVING(0);
    static constexpr BroadPhaseLayer MOVING(1);
    static constexpr uint NUM_LAYERS(2);
}

class BPLayerInterfaceImpl final : public BroadPhaseLayerInterface {
public:
    BPLayerInterfaceImpl() {
        mObjectToBroadPhase[Layers::NON_MOVING] = BroadPhaseLayers::NON_MOVING;
        mObjectToBroadPhase[Layers::MOVING] = BroadPhaseLayers::MOVING;
    }

    uint GetNumBroadPhaseLayers() const override {
        return BroadPhaseLayers::NUM_LAYERS;
    }

    BroadPhaseLayer GetBroadPhaseLayer(ObjectLayer inLayer) const override {
        return mObjectToBroadPhase[inLayer];
    }

#if defined(JPH_EXTERNAL_PROFILE) || defined(JPH_PROFILE_ENABLED)
    const char *GetBroadPhaseLayerName(BroadPhaseLayer inLayer) const override {
        switch ((BroadPhaseLayer::Type)inLayer) {
        case (BroadPhaseLayer::Type)BroadPhaseLayers::NON_MOVING:
            return "NON_MOVING";
        case (BroadPhaseLayer::Type)BroadPhaseLayers::MOVING:
            return "MOVING";
        default:
            return "INVALID";
        }
    }
#endif

private:
    BroadPhaseLayer mObjectToBroadPhase[Layers::NUM_LAYERS];
};

class ObjectVsBroadPhaseLayerFilterImpl final : public ObjectVsBroadPhaseLayerFilter {
public:
    bool ShouldCollide(ObjectLayer inLayer1, BroadPhaseLayer inLayer2) const override {
        switch (inLayer1) {
        case Layers::NON_MOVING:
            return inLayer2 == BroadPhaseLayers::MOVING;
        case Layers::MOVING:
            return true;
        default:
            return false;
        }
    }
};

std::once_flag g_jolt_init_once;

void ensure_jolt_global_init() {
    std::call_once(g_jolt_init_once, []() {
        RegisterDefaultAllocator();
        Factory::sInstance = new Factory();
        RegisterTypes();
    });
}

inline BodyID decode_handle(uint64_t handle) {
    if (handle == 0) return BodyID();
    return BodyID(static_cast<uint32_t>(handle - 1));
}

inline uint64_t encode_handle(BodyID id) {
    if (id.IsInvalid()) return 0;
    return static_cast<uint64_t>(id.GetIndexAndSequenceNumber()) + 1;
}

inline Quat normalize_quat(const float q[4]) {
    float x = q[0], y = q[1], z = q[2], w = q[3];
    float len = std::sqrt(x * x + y * y + z * z + w * w);
    if (len > 1e-6f && std::isfinite(len)) {
        return Quat(x / len, y / len, z / len, w / len);
    }
    return Quat::sIdentity();
}

} // namespace

struct LayerPair {
    uint32_t memberships;
    uint32_t filters;
};

struct JoltWorld {
    TempAllocatorImpl temp_allocator;
    JobSystemThreadPool job_system;
    BPLayerInterfaceImpl bp_layer_interface;
    ObjectVsBroadPhaseLayerFilterImpl obj_vs_bp_filter;
    ObjectLayerPairFilterImpl obj_pair_filter;
    PhysicsSystem physics_system;
    std::unordered_map<uint32_t, LayerPair> body_layers;
    std::mutex layer_mutex;
    bool broadphase_dirty = false;
    ContactListener *contact_listener = nullptr;

    JoltWorld(
        uint32_t max_bodies,
        uint32_t max_body_pairs,
        uint32_t max_contact_constraints,
        uint32_t worker_threads,
        size_t temp_memory_bytes
    );
    ~JoltWorld();
};

namespace {

class LayerContactListener final : public ContactListener {
public:
    JoltWorld *world;
    explicit LayerContactListener(JoltWorld *w) : world(w) {}

    ValidateResult OnContactValidate(
        const Body &inBody1,
        const Body &inBody2,
        RVec3Arg,
        const CollideShapeResult &
    ) override {
        std::lock_guard<std::mutex> lock(world->layer_mutex);
        auto it1 = world->body_layers.find(inBody1.GetID().GetIndexAndSequenceNumber());
        auto it2 = world->body_layers.find(inBody2.GetID().GetIndexAndSequenceNumber());
        LayerPair l1 = (it1 != world->body_layers.end()) ? it1->second : LayerPair{0xFFFFFFFFu, 0xFFFFFFFFu};
        LayerPair l2 = (it2 != world->body_layers.end()) ? it2->second : LayerPair{0xFFFFFFFFu, 0xFFFFFFFFu};
        if ((l1.memberships & l2.filters) == 0 || (l2.memberships & l1.filters) == 0) {
            return ValidateResult::RejectAllContactsForThisBodyPair;
        }
        return ValidateResult::AcceptAllContactsForThisBodyPair;
    }
};

} // namespace

JoltWorld::JoltWorld(
    uint32_t max_bodies,
    uint32_t max_body_pairs,
    uint32_t max_contact_constraints,
    uint32_t worker_threads,
    size_t temp_memory_bytes
) :
    temp_allocator(static_cast<uint>(std::max<size_t>(1024 * 1024, temp_memory_bytes))),
    job_system(cMaxPhysicsJobs, cMaxPhysicsBarriers, static_cast<int>(worker_threads))
{
    const uint cNumBodyMutexes = 0;
    physics_system.Init(
        std::max<uint>(64, max_bodies),
        cNumBodyMutexes,
        std::max<uint>(64, max_body_pairs),
        std::max<uint>(64, max_contact_constraints),
        bp_layer_interface,
        obj_vs_bp_filter,
        obj_pair_filter
    );
    contact_listener = new LayerContactListener(this);
    physics_system.SetContactListener(contact_listener);
}

JoltWorld::~JoltWorld() {
    physics_system.SetContactListener(nullptr);
    delete contact_listener;
}

namespace {

class QueryBodyFilterImpl final : public BodyFilter {
public:
    JoltWorld *world;
    uint64_t exclude_entity;
    bool has_exclude;
    bool include_sensors;
    uint32_t layer_mask;

    QueryBodyFilterImpl(
        JoltWorld *w,
        uint64_t ex,
        bool has_ex,
        bool inc_sensors,
        uint32_t mask
    ) : world(w), exclude_entity(ex), has_exclude(has_ex), include_sensors(inc_sensors), layer_mask(mask) {}

    bool ShouldCollideLocked(const Body &inBody) const override {
        if (has_exclude && inBody.GetUserData() == exclude_entity) return false;
        if (!include_sensors && inBody.IsSensor()) return false;
        auto it = world->body_layers.find(inBody.GetID().GetIndexAndSequenceNumber());
        uint32_t body_layer = (it != world->body_layers.end()) ? it->second.memberships : 0xFFFFFFFFu;
        return (body_layer & layer_mask) != 0;
    }
};

} // namespace

extern "C" {

JoltWorld *jolt_world_create(void) {
    return jolt_world_create_ex(16384, 65536, 16384, 0, 16 * 1024 * 1024);
}

JoltWorld *jolt_world_create_ex(
    uint32_t max_bodies,
    uint32_t max_body_pairs,
    uint32_t max_contact_constraints,
    uint32_t worker_threads,
    size_t temp_memory_bytes
) {
    ensure_jolt_global_init();
    uint32_t threads = worker_threads;
    if (threads == 0) {
        unsigned hw = std::thread::hardware_concurrency();
        threads = hw > 1 ? static_cast<uint32_t>(hw - 1) : 1;
    }
    return new JoltWorld(max_bodies, max_body_pairs, max_contact_constraints, threads, temp_memory_bytes);
}

void jolt_world_destroy(JoltWorld *world) {
    delete world;
}

uint64_t jolt_world_create_body(
    JoltWorld *world,
    uint64_t entity_u64,
    const float pos[3],
    const float rot_quat[4],
    uint8_t body_type,
    float mass,
    float linear_damping,
    float angular_damping,
    float gravity_scale,
    uint8_t lock_axes_mask,
    bool lock_rotation,
    bool can_sleep,
    bool ccd,
    uint8_t shape_kind,
    float dim0,
    float dim1,
    float dim2,
    const float local_pos[3],
    const float local_rot[4],
    float friction,
    float restitution,
    bool is_sensor,
    uint32_t layer_memberships,
    uint32_t layer_filters
) {
    if (!world) return 0;

    ShapeRefC shape;
    if (shape_kind == 1) {
        shape = new SphereShape(std::max(0.01f, dim0));
    } else if (shape_kind == 2) {
        shape = new CapsuleShape(std::max(0.01f, dim1), std::max(0.01f, dim0));
    } else {
        shape = new BoxShape(Vec3(std::max(0.01f, dim0), std::max(0.01f, dim1), std::max(0.01f, dim2)));
    }

    if (local_pos && local_rot) {
        Quat lq = normalize_quat(local_rot);
        bool has_offset = (local_pos[0] != 0.0f || local_pos[1] != 0.0f || local_pos[2] != 0.0f ||
                           std::abs(lq.GetX()) > 1e-5f || std::abs(lq.GetY()) > 1e-5f ||
                           std::abs(lq.GetZ()) > 1e-5f || std::abs(lq.GetW() - 1.0f) > 1e-5f);
        if (has_offset) {
            RotatedTranslatedShapeSettings rt_settings(Vec3(local_pos[0], local_pos[1], local_pos[2]), lq, shape);
            ShapeSettings::ShapeResult res = rt_settings.Create();
            if (res.IsValid()) {
                shape = res.Get();
            }
        }
    }

    EMotionType motion = EMotionType::Dynamic;
    ObjectLayer layer = Layers::MOVING;
    EActivation activation = EActivation::Activate;
    if (body_type == 1) {
        motion = EMotionType::Static;
        layer = Layers::NON_MOVING;
        activation = EActivation::DontActivate;
    } else if (body_type == 2) {
        motion = EMotionType::Kinematic;
        layer = Layers::MOVING;
    }

    BodyCreationSettings settings(
        shape,
        RVec3(pos[0], pos[1], pos[2]),
        normalize_quat(rot_quat),
        motion,
        layer
    );
    settings.mUserData = entity_u64;
    settings.mAllowDynamicOrKinematic = true;
    settings.mAllowSleeping = can_sleep;
    settings.mMotionQuality = ccd ? EMotionQuality::LinearCast : EMotionQuality::Discrete;
    settings.mFriction = friction;
    settings.mRestitution = restitution;
    settings.mIsSensor = is_sensor;
    settings.mLinearDamping = linear_damping;
    settings.mAngularDamping = angular_damping;
    settings.mGravityFactor = gravity_scale;
    if (motion == EMotionType::Dynamic && mass > 0.0f) {
        settings.mOverrideMassProperties = EOverrideMassProperties::CalculateInertia;
        settings.mMassPropertiesOverride.mMass = mass;
    }

    EAllowedDOFs dofs = EAllowedDOFs::All;
    if ((lock_axes_mask & (1u << 0)) != 0) dofs = dofs & ~EAllowedDOFs::TranslationX;
    if ((lock_axes_mask & (1u << 1)) != 0) dofs = dofs & ~EAllowedDOFs::TranslationY;
    if ((lock_axes_mask & (1u << 2)) != 0) dofs = dofs & ~EAllowedDOFs::TranslationZ;
    if (lock_rotation || (lock_axes_mask & (1u << 3)) != 0) dofs = dofs & ~EAllowedDOFs::RotationX;
    if (lock_rotation || (lock_axes_mask & (1u << 4)) != 0) dofs = dofs & ~EAllowedDOFs::RotationY;
    if (lock_rotation || (lock_axes_mask & (1u << 5)) != 0) dofs = dofs & ~EAllowedDOFs::RotationZ;
    settings.mAllowedDOFs = dofs;

    BodyInterface &bi = world->physics_system.GetBodyInterface();
    BodyID id = bi.CreateAndAddBody(settings, activation);
    if (id.IsInvalid()) return 0;

    {
        std::lock_guard<std::mutex> lock(world->layer_mutex);
        world->body_layers[id.GetIndexAndSequenceNumber()] = LayerPair{layer_memberships, layer_filters};
    }

    world->broadphase_dirty = true;
    return encode_handle(id);
}

void jolt_world_destroy_body(JoltWorld *world, uint64_t body_handle) {
    if (!world) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    {
        std::lock_guard<std::mutex> lock(world->layer_mutex);
        world->body_layers.erase(id.GetIndexAndSequenceNumber());
    }
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    bi.RemoveBody(id);
    bi.DestroyBody(id);
}

void jolt_world_update_body(
    JoltWorld *world,
    uint64_t body_handle,
    uint8_t body_type,
    float mass,
    float linear_damping,
    float angular_damping,
    float gravity_scale,
    uint8_t lock_axes_mask,
    bool can_sleep,
    bool ccd
) {
    if (!world) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    EMotionType motion = EMotionType::Dynamic;
    ObjectLayer layer = Layers::MOVING;
    if (body_type == 1) {
        motion = EMotionType::Static;
        layer = Layers::NON_MOVING;
    } else if (body_type == 2) {
        motion = EMotionType::Kinematic;
    }
    bi.SetMotionType(id, motion, motion == EMotionType::Static ? EActivation::DontActivate : EActivation::Activate);
    bi.SetObjectLayer(id, layer);
    bi.SetGravityFactor(id, gravity_scale);
    bi.SetMotionQuality(id, ccd ? EMotionQuality::LinearCast : EMotionQuality::Discrete);
    world->broadphase_dirty = true;

    EAllowedDOFs dofs = EAllowedDOFs::All;
    if ((lock_axes_mask & (1u << 0)) != 0) dofs = dofs & ~EAllowedDOFs::TranslationX;
    if ((lock_axes_mask & (1u << 1)) != 0) dofs = dofs & ~EAllowedDOFs::TranslationY;
    if ((lock_axes_mask & (1u << 2)) != 0) dofs = dofs & ~EAllowedDOFs::TranslationZ;
    if ((lock_axes_mask & (1u << 3)) != 0) dofs = dofs & ~EAllowedDOFs::RotationX;
    if ((lock_axes_mask & (1u << 4)) != 0) dofs = dofs & ~EAllowedDOFs::RotationY;
    if ((lock_axes_mask & (1u << 5)) != 0) dofs = dofs & ~EAllowedDOFs::RotationZ;

    BodyLockWrite lock(world->physics_system.GetBodyLockInterface(), id);
    if (lock.Succeeded()) {
        Body &body = lock.GetBody();
        body.SetAllowSleeping(can_sleep);
        if (MotionProperties *mp = body.GetMotionPropertiesUnchecked()) {
            mp->SetLinearDamping(linear_damping);
            mp->SetAngularDamping(angular_damping);
            if (motion == EMotionType::Dynamic) {
                MassProperties m = body.GetShape()->GetMassProperties();
                if (mass > 0.0f) {
                    m.ScaleToMass(mass);
                }
                mp->SetMassProperties(dofs, m);
            }
        }
    }
}

void jolt_world_set_transform(JoltWorld *world, uint64_t body_handle, const float pos[3], const float rot_quat[4]) {
    if (!world) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    bi.SetPositionAndRotation(id, RVec3(pos[0], pos[1], pos[2]), normalize_quat(rot_quat), EActivation::Activate);
}

void jolt_world_move_kinematic(JoltWorld *world, uint64_t body_handle, const float pos[3], const float rot_quat[4], float dt) {
    if (!world) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    if (dt > 0.0f) {
        bi.MoveKinematic(id, RVec3(pos[0], pos[1], pos[2]), normalize_quat(rot_quat), dt);
    } else {
        bi.SetPositionAndRotation(id, RVec3(pos[0], pos[1], pos[2]), normalize_quat(rot_quat), EActivation::Activate);
    }
}

bool jolt_world_get_transform(JoltWorld *world, uint64_t body_handle, float out_pos[3], float out_quat[4]) {
    if (!world) return false;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return false;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    if (!bi.IsAdded(id)) return false;
    RVec3 p;
    Quat q;
    bi.GetPositionAndRotation(id, p, q);
    out_pos[0] = static_cast<float>(p.GetX());
    out_pos[1] = static_cast<float>(p.GetY());
    out_pos[2] = static_cast<float>(p.GetZ());
    out_quat[0] = q.GetX();
    out_quat[1] = q.GetY();
    out_quat[2] = q.GetZ();
    out_quat[3] = q.GetW();
    return true;
}

void jolt_world_set_velocity(JoltWorld *world, uint64_t body_handle, const float vel[3], const float ang_vel[3]) {
    if (!world) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    bi.SetLinearAndAngularVelocity(id, Vec3(vel[0], vel[1], vel[2]), Vec3(ang_vel[0], ang_vel[1], ang_vel[2]));
}

bool jolt_world_get_velocity(JoltWorld *world, uint64_t body_handle, float out_vel[3], float out_ang_vel[3]) {
    if (!world) return false;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return false;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    if (!bi.IsAdded(id)) return false;
    Vec3 v = bi.GetLinearVelocity(id);
    Vec3 av = bi.GetAngularVelocity(id);
    out_vel[0] = v.GetX();
    out_vel[1] = v.GetY();
    out_vel[2] = v.GetZ();
    out_ang_vel[0] = av.GetX();
    out_ang_vel[1] = av.GetY();
    out_ang_vel[2] = av.GetZ();
    return true;
}

void jolt_world_apply_force(JoltWorld *world, uint64_t body_handle, const float force[3], const float torque[3]) {
    if (!world) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    if (force[0] != 0.0f || force[1] != 0.0f || force[2] != 0.0f) {
        bi.AddForce(id, Vec3(force[0], force[1], force[2]));
    }
    if (torque[0] != 0.0f || torque[1] != 0.0f || torque[2] != 0.0f) {
        bi.AddTorque(id, Vec3(torque[0], torque[1], torque[2]));
    }
}

void jolt_world_apply_impulse(JoltWorld *world, uint64_t body_handle, const float impulse[3], const float angular_impulse[3]) {
    if (!world) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    if (impulse[0] != 0.0f || impulse[1] != 0.0f || impulse[2] != 0.0f) {
        bi.AddImpulse(id, Vec3(impulse[0], impulse[1], impulse[2]));
    }
    if (angular_impulse[0] != 0.0f || angular_impulse[1] != 0.0f || angular_impulse[2] != 0.0f) {
        bi.AddAngularImpulse(id, Vec3(angular_impulse[0], angular_impulse[1], angular_impulse[2]));
    }
}

bool jolt_world_step(JoltWorld *world, float dt, const float gravity[3]) {
    if (!world || dt <= 0.0f) return false;
    if (world->broadphase_dirty) {
        world->physics_system.OptimizeBroadPhase();
        world->broadphase_dirty = false;
    }
    world->physics_system.SetGravity(Vec3(gravity[0], gravity[1], gravity[2]));
    int collision_steps = (dt > (1.0f / 55.0f)) ? std::min(4, std::max(1, static_cast<int>(std::ceil(dt / (1.0f / 60.0f))))) : 1;
    EPhysicsUpdateError err = world->physics_system.Update(dt, collision_steps, &world->temp_allocator, &world->job_system);
    return err == EPhysicsUpdateError::None;
}

bool jolt_world_raycast(
    JoltWorld *world,
    const float origin[3],
    const float dir[3],
    float max_distance,
    uint64_t exclude_entity_u64,
    bool has_exclude,
    bool include_sensors,
    uint32_t layer_mask,
    uint64_t *out_entity_u64,
    float *out_distance,
    float out_point[3],
    float out_normal[3]
) {
    if (!world || max_distance <= 0.0f) return false;
    if (world->broadphase_dirty) {
        world->physics_system.OptimizeBroadPhase();
        world->broadphase_dirty = false;
    }

    Vec3 d(dir[0], dir[1], dir[2]);
    float len = d.Length();
    if (len <= 1e-6f) return false;
    Vec3 dir_norm = d / len;

    RRayCast ray(RVec3(origin[0], origin[1], origin[2]), dir_norm * max_distance);
    RayCastSettings rc_settings;
    ClosestHitCollisionCollector<CastRayCollector> collector;
    BroadPhaseLayerFilter bp_filter;
    ObjectLayerFilter obj_filter;

    std::lock_guard<std::mutex> layer_lock(world->layer_mutex);
    QueryBodyFilterImpl body_filter(world, exclude_entity_u64, has_exclude, include_sensors, layer_mask);
    world->physics_system.GetNarrowPhaseQuery().CastRay(
        ray,
        rc_settings,
        collector,
        bp_filter,
        obj_filter,
        body_filter
    );
    if (!collector.HadHit()) return false;
    const RayCastResult &hit = collector.mHit;

    BodyLockRead lock(world->physics_system.GetBodyLockInterface(), hit.mBodyID);
    if (!lock.Succeeded()) return false;
    const Body &body = lock.GetBody();

    RVec3 hit_pos = ray.GetPointOnRay(hit.mFraction);
    Vec3 normal = body.GetWorldSpaceSurfaceNormal(hit.mSubShapeID2, hit_pos);

    if (out_entity_u64) *out_entity_u64 = body.GetUserData();
    if (out_distance) *out_distance = hit.mFraction * max_distance;
    if (out_point) {
        out_point[0] = static_cast<float>(hit_pos.GetX());
        out_point[1] = static_cast<float>(hit_pos.GetY());
        out_point[2] = static_cast<float>(hit_pos.GetZ());
    }
    if (out_normal) {
        out_normal[0] = normal.GetX();
        out_normal[1] = normal.GetY();
        out_normal[2] = normal.GetZ();
    }
    return true;
}

} // extern "C"
