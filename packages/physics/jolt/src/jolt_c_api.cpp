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
#include <Jolt/Physics/Collision/Shape/CylinderShape.h>
#include <Jolt/Physics/Collision/Shape/ConvexHullShape.h>
#include <Jolt/Physics/Collision/Shape/MeshShape.h>
#include <Jolt/Physics/Collision/Shape/HeightFieldShape.h>
#include <Jolt/Physics/Collision/Shape/StaticCompoundShape.h>
#include <Jolt/Physics/Collision/Shape/MutableCompoundShape.h>
#include <Jolt/Physics/Collision/Shape/EmptyShape.h>
#include <Jolt/Physics/Collision/Shape/RotatedTranslatedShape.h>
#include <Jolt/Physics/Collision/RayCast.h>
#include <Jolt/Physics/Collision/ShapeCast.h>
#include <Jolt/Physics/Collision/CollideShape.h>
#include <Jolt/Physics/Collision/CollidePointResult.h>
#include <Jolt/Physics/Collision/CastResult.h>
#include <Jolt/Physics/Collision/CollisionCollectorImpl.h>
#include <Jolt/Physics/Collision/ContactListener.h>
#include <Jolt/Physics/Collision/EstimateCollisionResponse.h>
#include <Jolt/Physics/Body/BodyActivationListener.h>
#include <Jolt/Physics/Body/BodyCreationSettings.h>
#include <Jolt/Physics/Body/BodyFilter.h>
#include <Jolt/Physics/Body/BodyLock.h>
#include <Jolt/Physics/Body/BodyLockMulti.h>
#include <Jolt/Physics/Constraints/FixedConstraint.h>
#include <Jolt/Physics/Constraints/HingeConstraint.h>
#include <Jolt/Physics/Constraints/SliderConstraint.h>
#include <Jolt/Physics/Constraints/PointConstraint.h>
#include <Jolt/Physics/Constraints/ConeConstraint.h>
#include <Jolt/Physics/Constraints/DistanceConstraint.h>
#include <Jolt/Physics/Character/CharacterVirtual.h>

#include <algorithm>
#include <cfloat>
#include <cmath>
#include <cstring>
#include <mutex>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <vector>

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
    if (!q) return Quat::sIdentity();
    float x = q[0], y = q[1], z = q[2], w = q[3];
    float len = std::sqrt(x * x + y * y + z * z + w * w);
    if (len > 1e-6f && std::isfinite(len)) {
        return Quat(x / len, y / len, z / len, w / len);
    }
    return Quat::sIdentity();
}

inline Vec3 to_vec3(const float v[3]) {
    if (!v) return Vec3::sZero();
    return Vec3(v[0], v[1], v[2]);
}

inline EAllowedDOFs dofs_from_mask(uint8_t lock_axes_mask, bool lock_rotation) {
    EAllowedDOFs dofs = EAllowedDOFs::All;
    if ((lock_axes_mask & (1u << 0)) != 0) dofs = dofs & ~EAllowedDOFs::TranslationX;
    if ((lock_axes_mask & (1u << 1)) != 0) dofs = dofs & ~EAllowedDOFs::TranslationY;
    if ((lock_axes_mask & (1u << 2)) != 0) dofs = dofs & ~EAllowedDOFs::TranslationZ;
    if (lock_rotation || (lock_axes_mask & (1u << 3)) != 0) dofs = dofs & ~EAllowedDOFs::RotationX;
    if (lock_rotation || (lock_axes_mask & (1u << 4)) != 0) dofs = dofs & ~EAllowedDOFs::RotationY;
    if (lock_rotation || (lock_axes_mask & (1u << 5)) != 0) dofs = dofs & ~EAllowedDOFs::RotationZ;
    return dofs;
}

inline uint64_t make_body_pair_key(uint32_t a, uint32_t b) {
    uint32_t lo = std::min(a, b);
    uint32_t hi = std::max(a, b);
    return (static_cast<uint64_t>(lo) << 32) | static_cast<uint64_t>(hi);
}

struct SubShapePairKey {
    uint32_t body1;
    uint32_t sub1;
    uint32_t body2;
    uint32_t sub2;

    bool operator==(const SubShapePairKey &o) const {
        return body1 == o.body1 && sub1 == o.sub1 && body2 == o.body2 && sub2 == o.sub2;
    }
};

struct SubShapePairKeyHash {
    size_t operator()(const SubShapePairKey &k) const {
        uint64_t h1 = (static_cast<uint64_t>(k.body1) << 32) | k.sub1;
        uint64_t h2 = (static_cast<uint64_t>(k.body2) << 32) | k.sub2;
        return std::hash<uint64_t>{}(h1) ^ (std::hash<uint64_t>{}(h2) * 0x9e3779b97f4a7c15ULL);
    }
};

} // namespace

struct LayerPair {
    uint32_t memberships = 0xFFFFFFFFu;
    uint32_t filters = 0xFFFFFFFFu;
};

struct ColliderRecord {
    uint64_t id = 0;
    uint64_t body_handle = 0;
    uint64_t collider_entity = 0;
    JoltShapeDesc shape_desc{};
    ShapeRefC shape_ref;
    float local_pos[3]{0, 0, 0};
    float local_rot[4]{0, 0, 0, 1};
    float friction = 0.5f;
    float restitution = 0.0f;
    bool is_sensor = false;
    LayerPair layers{};
    BodyID aux_sensor_body_id{};
    bool is_primary_inline = false;
};

struct BodyRecord {
    BodyID body_id{};
    uint64_t entity_u64 = 0;
    uint8_t body_type = 0; // 0=dyn, 1=static, 2=kin
    float mass = 1.0f;
    float center_of_mass[3]{0, 0, 0};
    bool has_inertia_diagonal = false;
    float inertia_diagonal[3]{1, 1, 1};
    EAllowedDOFs allowed_dofs = EAllowedDOFs::All;
    bool lock_rotation = false;
    bool enabled = true;
    LayerPair default_layers{};
    std::vector<uint64_t> solid_colliders;
    std::vector<uint64_t> sensor_colliders;
};

struct JointRecord {
    uint64_t id = 0;
    uint64_t body_a_handle = 0;
    uint64_t body_b_handle = 0;
    BodyID body_a_id{};
    BodyID body_b_id{};
    uint64_t entity_a = 0;
    uint64_t entity_b = 0;
    uint8_t kind = 0;
    bool collide_connected = false;
    bool has_break_force = false;
    float break_force = 0.0f;
    bool has_break_torque = false;
    float break_torque = 0.0f;
    bool broken = false;
    Ref<TwoBodyConstraint> constraint;
};

struct ActiveContactInfo {
    uint64_t entity_a = 0;
    uint64_t entity_b = 0;
    uint64_t collider_entity_a = 0;
    uint64_t collider_entity_b = 0;
    bool is_sensor = false;
};

struct CharacterRecord {
    uint64_t id = 0;
    uint64_t entity_u64 = 0;
    LayerPair layers{};
    Ref<CharacterVirtual> character;
    CharacterContactListener *listener = nullptr;
};

struct JoltWorld {
    TempAllocatorImpl temp_allocator;
    JobSystemThreadPool job_system;
    BPLayerInterfaceImpl bp_layer_interface;
    ObjectVsBroadPhaseLayerFilterImpl obj_vs_bp_filter;
    ObjectLayerPairFilterImpl obj_pair_filter;
    PhysicsSystem physics_system;

    std::mutex state_mutex;
    std::unordered_map<uint64_t, BodyRecord> bodies;
    std::unordered_map<uint32_t, uint64_t> jolt_body_to_handle;
    std::unordered_map<uint64_t, ColliderRecord> colliders;
    std::mutex aux_mutex;
    std::unordered_map<uint32_t, uint64_t> aux_body_to_collider;
    std::unordered_map<uint64_t, RefConst<Shape>> shape_assets;
    std::unordered_map<uint64_t, JointRecord> joints;
    std::unordered_map<uint64_t, uint32_t> disabled_pair_counts;
    std::unordered_map<uint64_t, CharacterRecord> characters;

    uint64_t next_collider_id = 1;
    uint64_t next_shape_id = 1;
    uint64_t next_joint_id = 1;
    uint64_t next_char_id = 1;

    std::mutex events_mutex;
    std::vector<JoltCollisionEvent> pending_events;
    std::unordered_map<SubShapePairKey, ActiveContactInfo, SubShapePairKeyHash> active_contacts;

    std::mutex hooks_mutex;
    JoltPhysicsHooks hooks{};

    bool broadphase_dirty = false;
    ContactListener *contact_listener = nullptr;
    BodyActivationListener *activation_listener = nullptr;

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

ShapeRefC build_jolt_shape(JoltWorld *world, const JoltShapeDesc &desc) {
    switch (desc.kind) {
    case 0: // box
        return new BoxShape(Vec3(
            std::max(0.01f, desc.dim0),
            std::max(0.01f, desc.dim1),
            std::max(0.01f, desc.dim2)
        ));
    case 1: // sphere
        return new SphereShape(std::max(0.01f, desc.dim0));
    case 2: // capsule
        return new CapsuleShape(std::max(0.01f, desc.dim1), std::max(0.01f, desc.dim0));
    case 3: { // cylinder: CylinderShape(half_height, radius)
        float hh = std::max(0.01f, desc.dim1);
        float r = std::max(0.01f, desc.dim0);
        float convex_r = std::min(cDefaultConvexRadius, std::min(hh, r) * 0.5f);
        return new CylinderShape(hh, r, convex_r);
    }
    case 4: { // asset
        auto it = world->shape_assets.find(desc.asset_id);
        if (it != world->shape_assets.end()) {
            return it->second;
        }
        return nullptr;
    }
    default:
        return nullptr;
    }
}

ShapeRefC wrap_local_transform(ShapeRefC base, const float local_pos[3], const float local_rot[4]) {
    if (!base) return nullptr;
    Quat lq = normalize_quat(local_rot);
    Vec3 lp = to_vec3(local_pos);
    bool has_offset = (lp.LengthSq() > 1e-10f ||
                       std::abs(lq.GetX()) > 1e-5f || std::abs(lq.GetY()) > 1e-5f ||
                       std::abs(lq.GetZ()) > 1e-5f || std::abs(lq.GetW() - 1.0f) > 1e-5f);
    if (!has_offset) return base;
    RotatedTranslatedShapeSettings rt(lp, lq, base);
    ShapeSettings::ShapeResult res = rt.Create();
    if (res.IsValid()) return res.Get();
    return base;
}

void apply_mass_properties_to_body(Body &body, const BodyRecord &rec) {
    if (rec.body_type != 0) return;
    MotionProperties *mp = body.GetMotionPropertiesUnchecked();
    if (!mp) return;
    MassProperties m = body.GetShape()->GetMassProperties();
    if (rec.mass > 0.0f) {
        m.ScaleToMass(rec.mass);
    }
    if (rec.has_inertia_diagonal) {
        m.mInertia = Mat44::sScale(Vec3(
            std::max(1e-5f, rec.inertia_diagonal[0]),
            std::max(1e-5f, rec.inertia_diagonal[1]),
            std::max(1e-5f, rec.inertia_diagonal[2])
        ));
    }
    mp->SetMassProperties(rec.allowed_dofs, m);
}

void rebuild_body_solid_shape_locked(JoltWorld *world, BodyRecord &rec) {
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    if (rec.solid_colliders.empty()) {
        ShapeRefC empty_shape = new EmptyShape(Vec3::sZero());
        bi.SetShape(rec.body_id, empty_shape, false, EActivation::DontActivate);
        world->broadphase_dirty = true;
        return;
    }

    if (rec.solid_colliders.size() == 1) {
        uint64_t cid = rec.solid_colliders[0];
        auto cit = world->colliders.find(cid);
        if (cit != world->colliders.end()) {
            const ColliderRecord &crec = cit->second;
            ShapeRefC s = crec.shape_ref ? crec.shape_ref : build_jolt_shape(world, crec.shape_desc);
            if (s) {
                s = wrap_local_transform(s, crec.local_pos, crec.local_rot);
                bi.SetShape(rec.body_id, s, false, rec.body_type == 1 ? EActivation::DontActivate : EActivation::Activate);
                BodyLockWrite lock(world->physics_system.GetBodyLockInterface(), rec.body_id);
                if (lock.Succeeded()) {
                    Body &b = lock.GetBody();
                    b.SetFriction(crec.friction);
                    b.SetRestitution(crec.restitution);
                    b.SetIsSensor(crec.is_sensor);
                    apply_mass_properties_to_body(b, rec);
                }
                world->broadphase_dirty = true;
                return;
            }
        }
    }

    Ref<MutableCompoundShape> compound = new MutableCompoundShape();
    float first_friction = 0.5f;
    float first_restitution = 0.0f;
    bool first = true;
    for (uint64_t cid : rec.solid_colliders) {
        auto cit = world->colliders.find(cid);
        if (cit == world->colliders.end()) continue;
        const ColliderRecord &crec = cit->second;
        ShapeRefC s = crec.shape_ref ? crec.shape_ref : build_jolt_shape(world, crec.shape_desc);
        if (!s) continue;
        if (first) {
            first_friction = crec.friction;
            first_restitution = crec.restitution;
            first = false;
        }
        compound->AddShape(
            to_vec3(crec.local_pos),
            normalize_quat(crec.local_rot),
            s,
            static_cast<uint32_t>(cid)
        );
    }
    compound->AdjustCenterOfMass();
    bi.SetShape(rec.body_id, compound, false, rec.body_type == 1 ? EActivation::DontActivate : EActivation::Activate);
    BodyLockWrite lock(world->physics_system.GetBodyLockInterface(), rec.body_id);
    if (lock.Succeeded()) {
        Body &b = lock.GetBody();
        b.SetFriction(first_friction);
        b.SetRestitution(first_restitution);
        b.SetIsSensor(false);
        apply_mass_properties_to_body(b, rec);
    }
    world->broadphase_dirty = true;
}

void sync_aux_sensor_pose_locked(JoltWorld *world, const BodyRecord &rec, RVec3Arg parent_pos, QuatArg parent_rot) {
    if (rec.sensor_colliders.empty()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    for (uint64_t cid : rec.sensor_colliders) {
        auto cit = world->colliders.find(cid);
        if (cit == world->colliders.end()) continue;
        const ColliderRecord &crec = cit->second;
        if (crec.aux_sensor_body_id.IsInvalid() || !bi.IsAdded(crec.aux_sensor_body_id)) continue;
        RVec3 world_pos = parent_pos + RVec3(parent_rot * to_vec3(crec.local_pos));
        Quat world_rot = parent_rot * normalize_quat(crec.local_rot);
        bi.SetPositionAndRotation(
            crec.aux_sensor_body_id,
            world_pos,
            world_rot,
            rec.body_type == 1 ? EActivation::DontActivate : EActivation::Activate
        );
        if (rec.body_type != 1) {
            bi.SetLinearAndAngularVelocity(crec.aux_sensor_body_id, Vec3::sZero(), Vec3::sZero());
        }
    }
}

void sync_aux_sensors_pre_step_locked(JoltWorld *world, float dt) {
    if (dt <= 0.0f) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    for (const auto &kv : world->bodies) {
        const BodyRecord &rec = kv.second;
        if (!rec.enabled || rec.body_type == 1 || rec.sensor_colliders.empty()) continue;
        if (!bi.IsAdded(rec.body_id)) continue;

        RVec3 p;
        Quat q;
        bi.GetPositionAndRotation(rec.body_id, p, q);
        Vec3 v = bi.GetLinearVelocity(rec.body_id);
        Vec3 w = bi.GetAngularVelocity(rec.body_id);
        RVec3 p_next = p + RVec3(v * dt);
        Quat q_next = q;
        float wlen = w.Length();
        if (wlen > 1e-6f) {
            q_next = (Quat::sRotation(w / wlen, wlen * dt) * q).Normalized();
        }

        for (uint64_t cid : rec.sensor_colliders) {
            auto cit = world->colliders.find(cid);
            if (cit == world->colliders.end()) continue;
            const ColliderRecord &crec = cit->second;
            if (crec.aux_sensor_body_id.IsInvalid() || !bi.IsAdded(crec.aux_sensor_body_id)) continue;
            RVec3 world_pos = p_next + RVec3(q_next * to_vec3(crec.local_pos));
            Quat world_rot = q_next * normalize_quat(crec.local_rot);
            bi.MoveKinematic(crec.aux_sensor_body_id, world_pos, world_rot, dt);
        }
    }
}

void sync_all_aux_sensors_locked(JoltWorld *world) {
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    for (const auto &kv : world->bodies) {
        const BodyRecord &rec = kv.second;
        if (!rec.enabled || rec.sensor_colliders.empty()) continue;
        if (!bi.IsAdded(rec.body_id)) continue;
        RVec3 p;
        Quat q;
        bi.GetPositionAndRotation(rec.body_id, p, q);
        sync_aux_sensor_pose_locked(world, rec, p, q);
    }
}

struct ResolvedParticipant {
    uint64_t body_entity = 0;
    uint64_t collider_entity = 0;
    uint32_t memberships = 0xFFFFFFFFu;
    uint32_t filters = 0xFFFFFFFFu;
    bool is_sensor = false;
    uint8_t body_type = 0;
    float friction = 0.5f;
    float restitution = 0.0f;
    bool has_material = false;
    bool is_compound = false;
};

ResolvedParticipant resolve_body_subshape_locked(JoltWorld *world, const Body &body, const SubShapeID &sub_id) {
    ResolvedParticipant out;
    out.body_entity = body.GetUserData();
    out.collider_entity = out.body_entity;
    out.is_sensor = body.IsSensor();
    out.friction = body.GetFriction();
    out.restitution = body.GetRestitution();
    switch (body.GetMotionType()) {
    case EMotionType::Dynamic: out.body_type = 0; break;
    case EMotionType::Static: out.body_type = 1; break;
    case EMotionType::Kinematic: out.body_type = 2; break;
    }

    uint32_t bid_raw = body.GetID().GetIndexAndSequenceNumber();
    uint64_t aux_cid = 0;
    {
        std::lock_guard<std::mutex> aux_lock(world->aux_mutex);
        auto aux_it = world->aux_body_to_collider.find(bid_raw);
        if (aux_it != world->aux_body_to_collider.end()) aux_cid = aux_it->second;
    }
    if (aux_cid != 0) {
        auto cit = world->colliders.find(aux_cid);
        if (cit != world->colliders.end()) {
            out.collider_entity = (cit->second.collider_entity != 0) ? cit->second.collider_entity : out.body_entity;
            out.memberships = cit->second.layers.memberships;
            out.filters = cit->second.layers.filters;
            out.is_sensor = cit->second.is_sensor;
            out.friction = cit->second.friction;
            out.restitution = cit->second.restitution;
            out.has_material = true;
            return out;
        }
    }

    auto bit = world->jolt_body_to_handle.find(bid_raw);
    if (bit != world->jolt_body_to_handle.end()) {
        auto rec_it = world->bodies.find(bit->second);
        if (rec_it != world->bodies.end()) {
            const BodyRecord &rec = rec_it->second;
            out.memberships = rec.default_layers.memberships;
            out.filters = rec.default_layers.filters;
            const Shape *shape = body.GetShape();
            out.is_compound = (rec.solid_colliders.size() > 1) ||
                              (shape && shape->GetSubType() == EShapeSubType::MutableCompound);
            if (shape && shape->GetSubType() == EShapeSubType::MutableCompound) {
                const CompoundShape *cs = static_cast<const CompoundShape *>(shape);
                SubShapeID rem;
                uint32_t idx = cs->GetSubShapeIndexFromID(sub_id, rem);
                if (idx < cs->GetNumSubShapes()) {
                    uint64_t cid = static_cast<uint64_t>(cs->GetCompoundUserData(idx));
                    auto cit = world->colliders.find(cid);
                    if (cit != world->colliders.end()) {
                        out.collider_entity = (cit->second.collider_entity != 0) ? cit->second.collider_entity : out.body_entity;
                        out.memberships = cit->second.layers.memberships;
                        out.filters = cit->second.layers.filters;
                        out.is_sensor = cit->second.is_sensor;
                        out.friction = cit->second.friction;
                        out.restitution = cit->second.restitution;
                        out.has_material = true;
                    }
                }
            } else if (rec.solid_colliders.size() == 1) {
                auto cit = world->colliders.find(rec.solid_colliders[0]);
                if (cit != world->colliders.end()) {
                    out.collider_entity = (cit->second.collider_entity != 0) ? cit->second.collider_entity : out.body_entity;
                    out.memberships = cit->second.layers.memberships;
                    out.filters = cit->second.layers.filters;
                    out.is_sensor = cit->second.is_sensor;
                    out.friction = cit->second.friction;
                    out.restitution = cit->second.restitution;
                    out.has_material = true;
                }
            }
        }
    }
    return out;
}

class JoltContactListenerImpl final : public ContactListener {
public:
    JoltWorld *world;
    explicit JoltContactListenerImpl(JoltWorld *w) : world(w) {}

    ValidateResult OnContactValidate(
        const Body &inBody1,
        const Body &inBody2,
        RVec3Arg,
        const CollideShapeResult &inCollisionResult
    ) override {
        ResolvedParticipant p1, p2;
        {
            std::lock_guard<std::mutex> lock(world->state_mutex);
            uint64_t pair_key = make_body_pair_key(
                inBody1.GetID().GetIndexAndSequenceNumber(),
                inBody2.GetID().GetIndexAndSequenceNumber()
            );
            if (world->disabled_pair_counts.find(pair_key) != world->disabled_pair_counts.end()) {
                return ValidateResult::RejectAllContactsForThisBodyPair;
            }
            p1 = resolve_body_subshape_locked(world, inBody1, inCollisionResult.mSubShapeID1);
            p2 = resolve_body_subshape_locked(world, inBody2, inCollisionResult.mSubShapeID2);
        }

        const bool is_compound = p1.is_compound || p2.is_compound;
        if ((p1.memberships & p2.filters) == 0 || (p2.memberships & p1.filters) == 0) {
            return is_compound ? ValidateResult::RejectContact : ValidateResult::RejectAllContactsForThisBodyPair;
        }

        JoltPhysicsHooks h;
        {
            std::lock_guard<std::mutex> lock(world->hooks_mutex);
            h = world->hooks;
        }
        if (h.filter_contact) {
            if (!h.filter_contact(h.context, p1.body_entity, p2.body_entity)) {
                return is_compound ? ValidateResult::RejectContact : ValidateResult::RejectAllContactsForThisBodyPair;
            }
        }
        return is_compound ? ValidateResult::AcceptContact : ValidateResult::AcceptAllContactsForThisBodyPair;
    }

    void apply_contact_hooks(
        const Body &inBody1,
        const Body &inBody2,
        const ContactManifold &inManifold,
        ContactSettings &ioSettings,
        const ResolvedParticipant &p1,
        const ResolvedParticipant &p2,
        float out_normal[3]
    ) {
        Vec3 n = inManifold.mWorldSpaceNormal;
        out_normal[0] = n.GetX();
        out_normal[1] = n.GetY();
        out_normal[2] = n.GetZ();

        JoltPhysicsHooks h;
        {
            std::lock_guard<std::mutex> lock(world->hooks_mutex);
            h = world->hooks;
        }

        if (h.modify_contact) {
            h.modify_contact(h.context, p1.body_entity, p2.body_entity, out_normal);
        }

        if (h.modify_contact_settings) {
            RVec3 pt = !inManifold.mRelativeContactPointsOn1.empty()
                ? inManifold.GetWorldSpaceContactPointOn1(0)
                : inManifold.mBaseOffset;
            JoltContactModInfo info{};
            info.entity_a = p1.body_entity;
            info.entity_b = p2.body_entity;
            info.collider_entity_a = p1.collider_entity;
            info.collider_entity_b = p2.collider_entity;
            info.point[0] = static_cast<float>(pt.GetX());
            info.point[1] = static_cast<float>(pt.GetY());
            info.point[2] = static_cast<float>(pt.GetZ());
            info.normal[0] = out_normal[0];
            info.normal[1] = out_normal[1];
            info.normal[2] = out_normal[2];
            info.penetration_depth = inManifold.mPenetrationDepth;
            info.is_sensor = ioSettings.mIsSensor || p1.is_sensor || p2.is_sensor;

            JoltContactSettings cs{};
            cs.friction = ioSettings.mCombinedFriction;
            cs.restitution = ioSettings.mCombinedRestitution;
            cs.surface_velocity[0] = ioSettings.mRelativeLinearSurfaceVelocity.GetX();
            cs.surface_velocity[1] = ioSettings.mRelativeLinearSurfaceVelocity.GetY();
            cs.surface_velocity[2] = ioSettings.mRelativeLinearSurfaceVelocity.GetZ();
            cs.mass_scale_a = ioSettings.mInvMassScale1;
            cs.mass_scale_b = ioSettings.mInvMassScale2;
            cs.is_sensor = ioSettings.mIsSensor;
            cs.enabled = true;

            h.modify_contact_settings(h.context, &info, &cs);

            if (!cs.enabled) {
                ioSettings.mInvMassScale1 = 0.0f;
                ioSettings.mInvMassScale2 = 0.0f;
                ioSettings.mInvInertiaScale1 = 0.0f;
                ioSettings.mInvInertiaScale2 = 0.0f;
                ioSettings.mIsSensor = true;
            } else {
                ioSettings.mCombinedFriction = cs.friction;
                ioSettings.mCombinedRestitution = cs.restitution;
                ioSettings.mRelativeLinearSurfaceVelocity = Vec3(cs.surface_velocity[0], cs.surface_velocity[1], cs.surface_velocity[2]);
                ioSettings.mInvMassScale1 = cs.mass_scale_a;
                ioSettings.mInvInertiaScale1 = cs.mass_scale_a;
                ioSettings.mInvMassScale2 = cs.mass_scale_b;
                ioSettings.mInvInertiaScale2 = cs.mass_scale_b;
                ioSettings.mIsSensor = cs.is_sensor;
            }
        }
        (void)inBody1;
        (void)inBody2;
    }

    void OnContactAdded(
        const Body &inBody1,
        const Body &inBody2,
        const ContactManifold &inManifold,
        ContactSettings &ioSettings
    ) override {
        ResolvedParticipant p1, p2;
        {
            std::lock_guard<std::mutex> lock(world->state_mutex);
            p1 = resolve_body_subshape_locked(world, inBody1, inManifold.mSubShapeID1);
            p2 = resolve_body_subshape_locked(world, inBody2, inManifold.mSubShapeID2);
        }

        if (p1.has_material || p2.has_material) {
            float f1 = std::max(0.0f, p1.friction);
            float f2 = std::max(0.0f, p2.friction);
            ioSettings.mCombinedFriction = std::sqrt(f1 * f2);
            ioSettings.mCombinedRestitution = std::max(p1.restitution, p2.restitution);
        }

        float normal[3];
        apply_contact_hooks(inBody1, inBody2, inManifold, ioSettings, p1, p2, normal);

        bool is_sensor = ioSettings.mIsSensor || p1.is_sensor || p2.is_sensor;
        RVec3 pt = !inManifold.mRelativeContactPointsOn1.empty()
            ? inManifold.GetWorldSpaceContactPointOn1(0)
            : inManifold.mBaseOffset;
        Vec3 rel_vel = inBody2.GetLinearVelocity() - inBody1.GetLinearVelocity();

        float impulse = 0.0f;
        if (!is_sensor) {
            CollisionEstimationResult est;
            EstimateCollisionResponse(inBody1, inBody2, inManifold, est, ioSettings, 1.0f, 4);
            for (float ci : est.mContactImpulse) {
                impulse += std::abs(ci);
            }
        }

        JoltCollisionEvent ev{};
        ev.entity_a = p1.body_entity;
        ev.entity_b = p2.body_entity;
        ev.collider_entity_a = p1.collider_entity;
        ev.collider_entity_b = p2.collider_entity;
        ev.phase = 0; // started
        ev.kind = 0;  // contact
        ev.is_sensor = is_sensor;
        ev.has_impulse = !is_sensor && impulse > 0.0f;
        ev.normal[0] = normal[0];
        ev.normal[1] = normal[1];
        ev.normal[2] = normal[2];
        ev.point[0] = static_cast<float>(pt.GetX());
        ev.point[1] = static_cast<float>(pt.GetY());
        ev.point[2] = static_cast<float>(pt.GetZ());
        ev.penetration_depth = inManifold.mPenetrationDepth;
        ev.relative_velocity[0] = rel_vel.GetX();
        ev.relative_velocity[1] = rel_vel.GetY();
        ev.relative_velocity[2] = rel_vel.GetZ();
        ev.impulse = impulse;

        SubShapePairKey key{
            inBody1.GetID().GetIndexAndSequenceNumber(),
            inManifold.mSubShapeID1.GetValue(),
            inBody2.GetID().GetIndexAndSequenceNumber(),
            inManifold.mSubShapeID2.GetValue()
        };

        std::lock_guard<std::mutex> lock(world->events_mutex);
        world->active_contacts[key] = ActiveContactInfo{
            p1.body_entity, p2.body_entity, p1.collider_entity, p2.collider_entity, is_sensor
        };
        world->pending_events.push_back(ev);
    }

    void OnContactPersisted(
        const Body &inBody1,
        const Body &inBody2,
        const ContactManifold &inManifold,
        ContactSettings &ioSettings
    ) override {
        ResolvedParticipant p1, p2;
        {
            std::lock_guard<std::mutex> lock(world->state_mutex);
            p1 = resolve_body_subshape_locked(world, inBody1, inManifold.mSubShapeID1);
            p2 = resolve_body_subshape_locked(world, inBody2, inManifold.mSubShapeID2);
        }
        if (p1.has_material || p2.has_material) {
            float f1 = std::max(0.0f, p1.friction);
            float f2 = std::max(0.0f, p2.friction);
            ioSettings.mCombinedFriction = std::sqrt(f1 * f2);
            ioSettings.mCombinedRestitution = std::max(p1.restitution, p2.restitution);
        }

        float normal[3];
        apply_contact_hooks(inBody1, inBody2, inManifold, ioSettings, p1, p2, normal);
    }

    void OnContactRemoved(const SubShapeIDPair &inSubShapePair) override {
        SubShapePairKey key{
            inSubShapePair.GetBody1ID().GetIndexAndSequenceNumber(),
            inSubShapePair.GetSubShapeID1().GetValue(),
            inSubShapePair.GetBody2ID().GetIndexAndSequenceNumber(),
            inSubShapePair.GetSubShapeID2().GetValue()
        };
        std::lock_guard<std::mutex> lock(world->events_mutex);
        auto it = world->active_contacts.find(key);
        if (it == world->active_contacts.end()) return;
        ActiveContactInfo info = it->second;
        world->active_contacts.erase(it);

        JoltCollisionEvent ev{};
        ev.entity_a = info.entity_a;
        ev.entity_b = info.entity_b;
        ev.collider_entity_a = info.collider_entity_a;
        ev.collider_entity_b = info.collider_entity_b;
        ev.phase = 1; // ended
        ev.kind = 0;  // contact
        ev.is_sensor = info.is_sensor;
        world->pending_events.push_back(ev);
    }
};

class JoltBodyActivationListenerImpl final : public BodyActivationListener {
public:
    JoltWorld *world;
    explicit JoltBodyActivationListenerImpl(JoltWorld *w) : world(w) {}

    void OnBodyActivated(const BodyID &inBodyID, uint64 inBodyUserData) override {
        {
            std::lock_guard<std::mutex> lock(world->aux_mutex);
            if (world->aux_body_to_collider.find(inBodyID.GetIndexAndSequenceNumber()) != world->aux_body_to_collider.end()) {
                return;
            }
        }
        JoltCollisionEvent ev{};
        ev.entity_a = inBodyUserData;
        ev.entity_b = UINT64_MAX;
        ev.collider_entity_a = inBodyUserData;
        ev.collider_entity_b = UINT64_MAX;
        ev.kind = 2; // wake
        std::lock_guard<std::mutex> lock(world->events_mutex);
        world->pending_events.push_back(ev);
    }

    void OnBodyDeactivated(const BodyID &inBodyID, uint64 inBodyUserData) override {
        {
            std::lock_guard<std::mutex> lock(world->aux_mutex);
            if (world->aux_body_to_collider.find(inBodyID.GetIndexAndSequenceNumber()) != world->aux_body_to_collider.end()) {
                return;
            }
        }
        JoltCollisionEvent ev{};
        ev.entity_a = inBodyUserData;
        ev.entity_b = UINT64_MAX;
        ev.collider_entity_a = inBodyUserData;
        ev.collider_entity_b = UINT64_MAX;
        ev.kind = 1; // sleep
        std::lock_guard<std::mutex> lock(world->events_mutex);
        world->pending_events.push_back(ev);
    }
};

class QueryBodyFilterImpl final : public BodyFilter {
public:
    JoltWorld *world;
    JoltQueryFilter filter;

    QueryBodyFilterImpl(JoltWorld *w, const JoltQueryFilter *f) : world(w) {
        if (f) {
            filter = *f;
        } else {
            filter = {};
            filter.layers = 0xFFFFFFFFu;
            filter.include_dynamic = true;
            filter.include_static = true;
            filter.include_kinematic = true;
        }
    }

    bool ShouldCollideLocked(const Body &inBody) const override {
        if (filter.has_exclude_entity && inBody.GetUserData() == filter.exclude_entity) return false;
        if (!filter.include_sensors && inBody.IsSensor()) return false;
        switch (inBody.GetMotionType()) {
        case EMotionType::Dynamic:
            if (!filter.include_dynamic) return false;
            break;
        case EMotionType::Static:
            if (!filter.include_static) return false;
            break;
        case EMotionType::Kinematic:
            if (!filter.include_kinematic) return false;
            break;
        }
        return true;
    }
};

bool accept_subshape_hit_locked(
    JoltWorld *world,
    const JoltQueryFilter *filter,
    const Body &body,
    const SubShapeID &sub_id,
    ResolvedParticipant &out_p
) {
    out_p = resolve_body_subshape_locked(world, body, sub_id);
    if (!filter) return true;
    if (filter->has_exclude_entity && out_p.body_entity == filter->exclude_entity) return false;
    if (filter->has_exclude_collider && out_p.collider_entity == filter->exclude_collider) return false;
    if (!filter->include_sensors && out_p.is_sensor) return false;
    if ((out_p.memberships & filter->layers) == 0) return false;
    if (filter->predicate) {
        if (!filter->predicate(filter->predicate_ctx, out_p.body_entity, out_p.collider_entity)) return false;
    }
    return true;
}

class FilteredCastRayCollector final : public CastRayCollector {
public:
    JoltWorld *world;
    const JoltQueryFilter *filter;
    bool closest_only;
    bool has_best = false;
    RayCastResult best_hit;
    ResolvedParticipant best_p;
    std::vector<std::pair<RayCastResult, ResolvedParticipant>> all_hits;

    FilteredCastRayCollector(JoltWorld *w, const JoltQueryFilter *f, bool closest)
        : world(w), filter(f), closest_only(closest) {}

    void AddHit(const RayCastResult &inResult) override {
        BodyLockRead lock(world->physics_system.GetBodyLockInterfaceNoLock(), inResult.mBodyID);
        if (!lock.Succeeded()) return;
        const Body &body = lock.GetBody();
        ResolvedParticipant p;
        if (!accept_subshape_hit_locked(world, filter, body, inResult.mSubShapeID2, p)) return;

        if (closest_only) {
            if (!has_best || inResult.mFraction < best_hit.mFraction) {
                has_best = true;
                best_hit = inResult;
                best_p = p;
                UpdateEarlyOutFraction(inResult.mFraction);
            }
        } else {
            all_hits.emplace_back(inResult, p);
        }
    }
};

class FilteredCastShapeCollector final : public CastShapeCollector {
public:
    JoltWorld *world;
    const JoltQueryFilter *filter;
    bool closest_only;
    bool has_best = false;
    ShapeCastResult best_hit;
    ResolvedParticipant best_p;
    std::vector<std::pair<ShapeCastResult, ResolvedParticipant>> all_hits;

    FilteredCastShapeCollector(JoltWorld *w, const JoltQueryFilter *f, bool closest)
        : world(w), filter(f), closest_only(closest) {}

    void AddHit(const ShapeCastResult &inResult) override {
        BodyLockRead lock(world->physics_system.GetBodyLockInterfaceNoLock(), inResult.mBodyID2);
        if (!lock.Succeeded()) return;
        const Body &body = lock.GetBody();
        ResolvedParticipant p;
        if (!accept_subshape_hit_locked(world, filter, body, inResult.mSubShapeID2, p)) return;

        if (closest_only) {
            if (!has_best || inResult.mFraction < best_hit.mFraction) {
                has_best = true;
                best_hit = inResult;
                best_p = p;
                UpdateEarlyOutFraction(inResult.GetEarlyOutFraction());
            }
        } else {
            all_hits.emplace_back(inResult, p);
        }
    }
};

class FilteredOverlapCollector final : public CollideShapeCollector {
public:
    JoltWorld *world;
    const JoltQueryFilter *filter;
    bool any_only;
    bool found_any = false;
    std::vector<JoltOverlapHit> hits;
    std::unordered_set<uint64_t> seen_pairs;

    FilteredOverlapCollector(JoltWorld *w, const JoltQueryFilter *f, bool any)
        : world(w), filter(f), any_only(any) {}

    void AddHit(const CollideShapeResult &inResult) override {
        BodyLockRead lock(world->physics_system.GetBodyLockInterfaceNoLock(), inResult.mBodyID2);
        if (!lock.Succeeded()) return;
        const Body &body = lock.GetBody();
        ResolvedParticipant p;
        if (!accept_subshape_hit_locked(world, filter, body, inResult.mSubShapeID2, p)) return;

        if (any_only) {
            found_any = true;
            ForceEarlyOut();
            return;
        }
        uint64_t key = p.body_entity ^ (p.collider_entity * 0x9e3779b97f4a7c15ULL);
        if (seen_pairs.insert(key).second) {
            hits.push_back(JoltOverlapHit{p.body_entity, p.collider_entity});
        }
    }
};

class FilteredClosestPointCollector final : public CollideShapeCollector {
public:
    JoltWorld *world;
    const JoltQueryFilter *filter;
    Vec3 query_point;
    bool has_best = false;
    float best_dist_sq = FLT_MAX;
    JoltClosestPointResult best_res{};

    FilteredClosestPointCollector(JoltWorld *w, const JoltQueryFilter *f, Vec3Arg pt)
        : world(w), filter(f), query_point(pt) {}

    void AddHit(const CollideShapeResult &inResult) override {
        BodyLockRead lock(world->physics_system.GetBodyLockInterfaceNoLock(), inResult.mBodyID2);
        if (!lock.Succeeded()) return;
        const Body &body = lock.GetBody();
        ResolvedParticipant p;
        if (!accept_subshape_hit_locked(world, filter, body, inResult.mSubShapeID2, p)) return;

        bool inside = inResult.mPenetrationDepth > 0.0f;
        Vec3 closest = inResult.mContactPointOn2;
        float dist = inside ? 0.0f : (closest - query_point).Length();
        float dist_sq = inside ? -inResult.mPenetrationDepth : dist * dist;

        if (!has_best || dist_sq < best_dist_sq) {
            has_best = true;
            best_dist_sq = dist_sq;
            Vec3 n = -inResult.mPenetrationAxis;
            float nlen = n.Length();
            if (nlen > 1e-6f) n /= nlen; else n = Vec3::sAxisY();

            best_res.entity = p.body_entity;
            best_res.collider_entity = p.collider_entity;
            best_res.point[0] = closest.GetX();
            best_res.point[1] = closest.GetY();
            best_res.point[2] = closest.GetZ();
            best_res.normal[0] = n.GetX();
            best_res.normal[1] = n.GetY();
            best_res.normal[2] = n.GetZ();
            best_res.distance = dist;
            best_res.is_inside = inside;
        }
    }
};

void emit_aabb_lines(const AABox &box, const float color[4], JoltDebugLine *out, size_t cap, size_t &count) {
    Vec3 mn = box.mMin;
    Vec3 mx = box.mMax;
    const float x0 = mn.GetX(), y0 = mn.GetY(), z0 = mn.GetZ();
    const float x1 = mx.GetX(), y1 = mx.GetY(), z1 = mx.GetZ();
    const float corners[8][3] = {
        {x0, y0, z0}, {x1, y0, z0}, {x1, y1, z0}, {x0, y1, z0},
        {x0, y0, z1}, {x1, y0, z1}, {x1, y1, z1}, {x0, y1, z1}
    };
    const int edges[12][2] = {
        {0, 1}, {1, 2}, {2, 3}, {3, 0},
        {4, 5}, {5, 6}, {6, 7}, {7, 4},
        {0, 4}, {1, 5}, {2, 6}, {3, 7}
    };
    for (int i = 0; i < 12 && count < cap; ++i) {
        JoltDebugLine &l = out[count++];
        std::memcpy(l.start, corners[edges[i][0]], 12);
        std::memcpy(l.end, corners[edges[i][1]], 12);
        std::memcpy(l.color, color, 16);
    }
}

TwoBodyConstraint *build_constraint(
    const Body &body_a,
    const Body &body_b,
    const JoltJointDesc *desc
) {
    if (!desc) return nullptr;
    RVec3 pos_a = body_a.GetPosition();
    Quat rot_a = body_a.GetRotation();
    RVec3 pos_b = body_b.GetPosition();
    Quat rot_b = body_b.GetRotation();

    RVec3 wp_a = pos_a + RVec3(rot_a * to_vec3(desc->anchor_a));
    RVec3 wp_b = pos_b + RVec3(rot_b * to_vec3(desc->anchor_b));

    switch (desc->kind) {
    case 0: { // fixed
        FixedConstraintSettings s;
        s.mSpace = EConstraintSpace::WorldSpace;
        s.mAutoDetectPoint = false;
        s.mPoint1 = wp_a;
        s.mPoint2 = wp_b;
        Quat qa = rot_a * normalize_quat(desc->rot_a);
        Quat qb = rot_b * normalize_quat(desc->rot_b);
        s.mAxisX1 = qa * Vec3::sAxisX();
        s.mAxisY1 = qa * Vec3::sAxisY();
        s.mAxisX2 = qb * Vec3::sAxisX();
        s.mAxisY2 = qb * Vec3::sAxisY();
        return s.Create(const_cast<Body &>(body_a), const_cast<Body &>(body_b));
    }
    case 1: { // hinge
        HingeConstraintSettings s;
        s.mSpace = EConstraintSpace::WorldSpace;
        s.mPoint1 = wp_a;
        s.mPoint2 = wp_b;
        Vec3 ax1 = (rot_a * to_vec3(desc->axis_a)).NormalizedOr(Vec3::sAxisY());
        Vec3 ax2 = (rot_b * to_vec3(desc->axis_b)).NormalizedOr(Vec3::sAxisY());
        s.mHingeAxis1 = ax1;
        s.mHingeAxis2 = ax2;
        s.mNormalAxis1 = ax1.GetNormalizedPerpendicular();
        s.mNormalAxis2 = ax2.GetNormalizedPerpendicular();
        if (desc->has_limits) {
            s.mLimitsMin = std::max(-JPH_PI, std::min(JPH_PI, desc->limit_min));
            s.mLimitsMax = std::max(s.mLimitsMin, std::min(JPH_PI, desc->limit_max));
            if (desc->limit_stiffness > 0.0f) {
                s.mLimitsSpringSettings.mMode = ESpringMode::StiffnessAndDamping;
                s.mLimitsSpringSettings.mStiffness = desc->limit_stiffness;
                s.mLimitsSpringSettings.mDamping = std::max(0.0f, desc->limit_damping);
            }
        }
        if (desc->has_motor && desc->motor_enabled) {
            if (desc->motor_stiffness > 0.0f) {
                s.mMotorSettings.mSpringSettings.mMode = ESpringMode::StiffnessAndDamping;
                s.mMotorSettings.mSpringSettings.mStiffness = desc->motor_stiffness;
                s.mMotorSettings.mSpringSettings.mDamping = std::max(0.0f, desc->motor_damping);
            } else {
                s.mMotorSettings.mSpringSettings.mMode = ESpringMode::FrequencyAndDamping;
                s.mMotorSettings.mSpringSettings.mFrequency = 0.0f;
                s.mMotorSettings.mSpringSettings.mDamping = std::max(0.0f, desc->motor_damping);
            }
            if (desc->motor_max_force > 0.0f) {
                s.mMotorSettings.SetTorqueLimit(desc->motor_max_force);
            }
        }
        auto *hc = static_cast<HingeConstraint *>(s.Create(const_cast<Body &>(body_a), const_cast<Body &>(body_b)));
        if (hc && desc->has_motor && desc->motor_enabled) {
            if (desc->motor_stiffness > 0.0f && std::abs(desc->motor_target_velocity) < 1e-6f) {
                hc->SetMotorState(EMotorState::Position);
                hc->SetTargetAngle(desc->motor_target_position);
            } else {
                hc->SetMotorState(EMotorState::Velocity);
                hc->SetTargetAngularVelocity(desc->motor_target_velocity);
            }
        }
        return hc;
    }
    case 2: { // slider
        SliderConstraintSettings s;
        s.mSpace = EConstraintSpace::WorldSpace;
        s.mAutoDetectPoint = false;
        s.mPoint1 = wp_a;
        s.mPoint2 = wp_b;
        Vec3 ax1 = (rot_a * to_vec3(desc->axis_a)).NormalizedOr(Vec3::sAxisX());
        Vec3 ax2 = (rot_b * to_vec3(desc->axis_b)).NormalizedOr(Vec3::sAxisX());
        s.mSliderAxis1 = ax1;
        s.mSliderAxis2 = ax2;
        s.mNormalAxis1 = ax1.GetNormalizedPerpendicular();
        s.mNormalAxis2 = ax2.GetNormalizedPerpendicular();
        if (desc->has_limits) {
            s.mLimitsMin = desc->limit_min;
            s.mLimitsMax = std::max(desc->limit_min, desc->limit_max);
            if (desc->limit_stiffness > 0.0f) {
                s.mLimitsSpringSettings.mMode = ESpringMode::StiffnessAndDamping;
                s.mLimitsSpringSettings.mStiffness = desc->limit_stiffness;
                s.mLimitsSpringSettings.mDamping = std::max(0.0f, desc->limit_damping);
            }
        }
        if (desc->has_motor && desc->motor_enabled) {
            if (desc->motor_stiffness > 0.0f) {
                s.mMotorSettings.mSpringSettings.mMode = ESpringMode::StiffnessAndDamping;
                s.mMotorSettings.mSpringSettings.mStiffness = desc->motor_stiffness;
                s.mMotorSettings.mSpringSettings.mDamping = std::max(0.0f, desc->motor_damping);
            } else {
                s.mMotorSettings.mSpringSettings.mMode = ESpringMode::FrequencyAndDamping;
                s.mMotorSettings.mSpringSettings.mFrequency = 0.0f;
                s.mMotorSettings.mSpringSettings.mDamping = std::max(0.0f, desc->motor_damping);
            }
            if (desc->motor_max_force > 0.0f) {
                s.mMotorSettings.SetForceLimit(desc->motor_max_force);
            }
        }
        auto *sc = static_cast<SliderConstraint *>(s.Create(const_cast<Body &>(body_a), const_cast<Body &>(body_b)));
        if (sc && desc->has_motor && desc->motor_enabled) {
            if (desc->motor_stiffness > 0.0f && std::abs(desc->motor_target_velocity) < 1e-6f) {
                sc->SetMotorState(EMotorState::Position);
                sc->SetTargetPosition(desc->motor_target_position);
            } else {
                sc->SetMotorState(EMotorState::Velocity);
                sc->SetTargetVelocity(desc->motor_target_velocity);
            }
        }
        return sc;
    }
    case 3: { // ball (PointConstraint or ConeConstraint)
        if (desc->has_cone_limit) {
            ConeConstraintSettings s;
            s.mSpace = EConstraintSpace::WorldSpace;
            s.mPoint1 = wp_a;
            s.mPoint2 = wp_b;
            s.mTwistAxis1 = (rot_a * Vec3::sAxisX()).NormalizedOr(Vec3::sAxisX());
            s.mTwistAxis2 = (rot_b * Vec3::sAxisX()).NormalizedOr(Vec3::sAxisX());
            s.mHalfConeAngle = std::max(0.0f, std::min(JPH_PI, desc->cone_limit_angle));
            return s.Create(const_cast<Body &>(body_a), const_cast<Body &>(body_b));
        } else {
            PointConstraintSettings s;
            s.mSpace = EConstraintSpace::WorldSpace;
            s.mPoint1 = wp_a;
            s.mPoint2 = wp_b;
            return s.Create(const_cast<Body &>(body_a), const_cast<Body &>(body_b));
        }
    }
    case 4: { // distance
        DistanceConstraintSettings s;
        s.mSpace = EConstraintSpace::WorldSpace;
        s.mPoint1 = wp_a;
        s.mPoint2 = wp_b;
        s.mMinDistance = std::max(0.0f, desc->min_distance);
        s.mMaxDistance = std::max(s.mMinDistance, desc->max_distance);
        if (desc->distance_stiffness > 0.0f) {
            s.mLimitsSpringSettings.mMode = ESpringMode::StiffnessAndDamping;
            s.mLimitsSpringSettings.mStiffness = desc->distance_stiffness;
            s.mLimitsSpringSettings.mDamping = std::max(0.0f, desc->distance_damping);
        }
        return s.Create(const_cast<Body &>(body_a), const_cast<Body &>(body_b));
    }
    default:
        return nullptr;
    }
}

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
    contact_listener = new JoltContactListenerImpl(this);
    activation_listener = new JoltBodyActivationListenerImpl(this);
    physics_system.SetContactListener(contact_listener);
    physics_system.SetBodyActivationListener(activation_listener);
}

JoltWorld::~JoltWorld() {
    for (auto &kv : characters) {
        if (kv.second.character) {
            kv.second.character->SetListener(nullptr);
        }
        delete kv.second.listener;
    }
    characters.clear();

    for (auto &kv : joints) {
        if (kv.second.constraint) {
            physics_system.RemoveConstraint(kv.second.constraint);
        }
    }
    joints.clear();

    physics_system.SetContactListener(nullptr);
    physics_system.SetBodyActivationListener(nullptr);
    delete contact_listener;
    delete activation_listener;
}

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

// -----------------------------------------------------------------------------
// Shape Assets
// -----------------------------------------------------------------------------

uint64_t jolt_world_create_convex_hull(JoltWorld *world, const float *points_xyz, size_t point_count) {
    if (!world || !points_xyz || point_count < 4) return 0;
    Array<Vec3> pts;
    pts.reserve(point_count);
    for (size_t i = 0; i < point_count; ++i) {
        pts.push_back(Vec3(points_xyz[i * 3 + 0], points_xyz[i * 3 + 1], points_xyz[i * 3 + 2]));
    }
    ConvexHullShapeSettings settings(pts, cDefaultConvexRadius);
    ShapeSettings::ShapeResult res = settings.Create();
    if (!res.IsValid()) {
        settings.mMaxConvexRadius = 0.0f;
        res = settings.Create();
    }
    if (!res.IsValid()) return 0;

    std::lock_guard<std::mutex> lock(world->state_mutex);
    uint64_t id = world->next_shape_id++;
    world->shape_assets[id] = res.Get();
    return id;
}

uint64_t jolt_world_create_triangle_mesh(
    JoltWorld *world,
    const float *vertices_xyz,
    size_t vertex_count,
    const uint32_t *indices,
    size_t index_count
) {
    if (!world || !vertices_xyz || !indices || vertex_count < 3 || index_count < 3) return 0;
    VertexList verts;
    verts.reserve(vertex_count);
    for (size_t i = 0; i < vertex_count; ++i) {
        verts.push_back(Float3(vertices_xyz[i * 3 + 0], vertices_xyz[i * 3 + 1], vertices_xyz[i * 3 + 2]));
    }
    IndexedTriangleList tris;
    tris.reserve(index_count / 3);
    for (size_t i = 0; i + 2 < index_count; i += 3) {
        tris.push_back(IndexedTriangle(indices[i], indices[i + 1], indices[i + 2]));
    }
    MeshShapeSettings settings(std::move(verts), std::move(tris));
    ShapeSettings::ShapeResult res = settings.Create();
    if (!res.IsValid()) return 0;

    std::lock_guard<std::mutex> lock(world->state_mutex);
    uint64_t id = world->next_shape_id++;
    world->shape_assets[id] = res.Get();
    return id;
}

uint64_t jolt_world_create_heightfield(
    JoltWorld *world,
    uint32_t rows,
    uint32_t cols,
    const float *heights,
    const float scale[3]
) {
    if (!world || !heights || rows < 2 || cols < 2) return 0;
    uint32_t n = std::max<uint32_t>(4, std::max(rows, cols));
    if (n % 2 != 0) n += 1;

    Array<float> samples(static_cast<size_t>(n) * static_cast<size_t>(n), 0.0f);
    for (uint32_t r = 0; r < n; ++r) {
        uint32_t sr = std::min(r, rows - 1);
        for (uint32_t c = 0; c < n; ++c) {
            uint32_t sc = std::min(c, cols - 1);
            samples[static_cast<size_t>(r) * n + c] = heights[static_cast<size_t>(sr) * cols + sc];
        }
    }

    Vec3 sc = scale ? Vec3(scale[0], scale[1], scale[2]) : Vec3::sOne();
    HeightFieldShapeSettings settings(samples.data(), Vec3::sZero(), sc, n);
    settings.mBlockSize = 2;
    ShapeSettings::ShapeResult res = settings.Create();
    if (!res.IsValid()) return 0;

    std::lock_guard<std::mutex> lock(world->state_mutex);
    uint64_t id = world->next_shape_id++;
    world->shape_assets[id] = res.Get();
    return id;
}

uint64_t jolt_world_create_compound_shape(
    JoltWorld *world,
    const JoltCompoundChildDesc *children,
    size_t child_count
) {
    if (!world || !children || child_count == 0) return 0;
    StaticCompoundShapeSettings settings;
    {
        std::lock_guard<std::mutex> lock(world->state_mutex);
        for (size_t i = 0; i < child_count; ++i) {
            ShapeRefC s = build_jolt_shape(world, children[i].shape);
            if (!s) return 0;
            settings.AddShape(
                to_vec3(children[i].local_translation),
                normalize_quat(children[i].local_rotation),
                s
            );
        }
    }
    ShapeSettings::ShapeResult res = settings.Create();
    if (!res.IsValid()) return 0;

    std::lock_guard<std::mutex> lock(world->state_mutex);
    uint64_t id = world->next_shape_id++;
    world->shape_assets[id] = res.Get();
    return id;
}

void jolt_world_destroy_shape(JoltWorld *world, uint64_t shape_id) {
    if (!world || shape_id == 0) return;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    world->shape_assets.erase(shape_id);
}

// -----------------------------------------------------------------------------
// Bodies
// -----------------------------------------------------------------------------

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
) {
    if (!world) return 0;
    std::lock_guard<std::mutex> lock(world->state_mutex);

    ShapeRefC shape;
    ShapeRefC base_shape;
    if (has_initial_collider && initial_shape) {
        base_shape = build_jolt_shape(world, *initial_shape);
        if (!base_shape) return 0;
        shape = wrap_local_transform(base_shape, local_pos, local_rot);
    } else {
        shape = new EmptyShape(Vec3::sZero());
    }

    EMotionType motion = EMotionType::Dynamic;
    ObjectLayer layer = Layers::MOVING;
    EActivation activation = start_asleep ? EActivation::DontActivate : EActivation::Activate;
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
    settings.mIsSensor = has_initial_collider ? is_sensor : false;
    settings.mLinearDamping = linear_damping;
    settings.mAngularDamping = angular_damping;
    settings.mGravityFactor = gravity_scale;
    if (motion == EMotionType::Dynamic) {
        if (has_inertia_diagonal && inertia_diagonal) {
            settings.mOverrideMassProperties = EOverrideMassProperties::MassAndInertiaProvided;
            settings.mMassPropertiesOverride.mMass = mass > 0.0f ? mass : 1.0f;
            settings.mMassPropertiesOverride.mInertia = Mat44::sScale(Vec3(
                std::max(1e-5f, inertia_diagonal[0]),
                std::max(1e-5f, inertia_diagonal[1]),
                std::max(1e-5f, inertia_diagonal[2])
            ));
        } else if (mass > 0.0f) {
            settings.mOverrideMassProperties = EOverrideMassProperties::CalculateInertia;
            settings.mMassPropertiesOverride.mMass = mass;
        }
    }

    EAllowedDOFs dofs = dofs_from_mask(lock_axes_mask, lock_rotation);
    settings.mAllowedDOFs = dofs;

    BodyInterface &bi = world->physics_system.GetBodyInterface();
    BodyID id = bi.CreateAndAddBody(settings, activation);
    if (id.IsInvalid()) return 0;

    uint64_t handle = encode_handle(id);
    BodyRecord rec;
    rec.body_id = id;
    rec.entity_u64 = entity_u64;
    rec.body_type = body_type;
    rec.mass = mass;
    if (center_of_mass) std::memcpy(rec.center_of_mass, center_of_mass, 12);
    rec.has_inertia_diagonal = has_inertia_diagonal;
    if (has_inertia_diagonal && inertia_diagonal) std::memcpy(rec.inertia_diagonal, inertia_diagonal, 12);
    rec.allowed_dofs = dofs;
    rec.lock_rotation = lock_rotation;
    rec.enabled = true;
    rec.default_layers = LayerPair{layer_memberships, layer_filters};

    if (has_initial_collider && initial_shape) {
        uint64_t cid = world->next_collider_id++;
        ColliderRecord crec;
        crec.id = cid;
        crec.body_handle = handle;
        crec.collider_entity = entity_u64;
        crec.shape_desc = *initial_shape;
        crec.shape_ref = base_shape;
        if (local_pos) std::memcpy(crec.local_pos, local_pos, 12);
        if (local_rot) std::memcpy(crec.local_rot, local_rot, 16);
        crec.friction = friction;
        crec.restitution = restitution;
        crec.is_sensor = is_sensor;
        crec.layers = LayerPair{layer_memberships, layer_filters};
        crec.is_primary_inline = true;
        world->colliders[cid] = crec;
        rec.solid_colliders.push_back(cid);
    }

    world->jolt_body_to_handle[id.GetIndexAndSequenceNumber()] = handle;
    world->bodies[handle] = std::move(rec);
    world->broadphase_dirty = true;
    return handle;
}

void jolt_world_destroy_body(JoltWorld *world, uint64_t body_handle) {
    if (!world || body_handle == 0) return;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto bit = world->bodies.find(body_handle);
    if (bit == world->bodies.end()) return;

    BodyRecord &rec = bit->second;
    BodyInterface &bi = world->physics_system.GetBodyInterface();

    for (uint64_t cid : rec.solid_colliders) {
        world->colliders.erase(cid);
    }
    for (uint64_t cid : rec.sensor_colliders) {
        auto cit = world->colliders.find(cid);
        if (cit != world->colliders.end()) {
            BodyID aux = cit->second.aux_sensor_body_id;
            if (!aux.IsInvalid()) {
                {
                    std::lock_guard<std::mutex> aux_lock(world->aux_mutex);
                    world->aux_body_to_collider.erase(aux.GetIndexAndSequenceNumber());
                }
                bi.RemoveBody(aux);
                bi.DestroyBody(aux);
            }
            world->colliders.erase(cit);
        }
    }

    world->jolt_body_to_handle.erase(rec.body_id.GetIndexAndSequenceNumber());
    if (bi.IsAdded(rec.body_id)) {
        bi.RemoveBody(rec.body_id);
    }
    bi.DestroyBody(rec.body_id);
    world->bodies.erase(bit);
}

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
) {
    if (!world || body_handle == 0) return;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto bit = world->bodies.find(body_handle);
    if (bit == world->bodies.end()) return;
    BodyRecord &rec = bit->second;
    BodyID id = rec.body_id;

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

    rec.body_type = body_type;
    rec.mass = mass;
    if (center_of_mass) std::memcpy(rec.center_of_mass, center_of_mass, 12);
    rec.has_inertia_diagonal = has_inertia_diagonal;
    if (has_inertia_diagonal && inertia_diagonal) std::memcpy(rec.inertia_diagonal, inertia_diagonal, 12);
    rec.allowed_dofs = dofs_from_mask(lock_axes_mask, rec.lock_rotation);
    world->broadphase_dirty = true;

    BodyLockWrite body_lock(world->physics_system.GetBodyLockInterface(), id);
    if (body_lock.Succeeded()) {
        Body &body = body_lock.GetBody();
        body.SetAllowSleeping(can_sleep);
        if (MotionProperties *mp = body.GetMotionPropertiesUnchecked()) {
            mp->SetLinearDamping(linear_damping);
            mp->SetAngularDamping(angular_damping);
            apply_mass_properties_to_body(body, rec);
        }
    }

    for (uint64_t cid : rec.sensor_colliders) {
        auto cit = world->colliders.find(cid);
        if (cit == world->colliders.end() || cit->second.aux_sensor_body_id.IsInvalid()) continue;
        BodyID aux = cit->second.aux_sensor_body_id;
        EMotionType aux_motion = (body_type == 1) ? EMotionType::Static : EMotionType::Kinematic;
        EActivation aux_act = (body_type == 1) ? EActivation::DontActivate : EActivation::Activate;
        bi.SetMotionType(aux, aux_motion, aux_act);
        bi.SetObjectLayer(aux, layer);
    }
}

// -----------------------------------------------------------------------------
// Colliders
// -----------------------------------------------------------------------------

uint64_t jolt_world_create_collider(
    JoltWorld *world,
    uint64_t body_handle,
    uint64_t collider_entity_u64,
    const JoltShapeDesc *shape_desc,
    const float local_pos[3],
    const float local_rot[4],
    float friction,
    float restitution,
    bool is_sensor,
    uint32_t layer_memberships,
    uint32_t layer_filters
) {
    if (!world || body_handle == 0 || !shape_desc) return 0;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto bit = world->bodies.find(body_handle);
    if (bit == world->bodies.end()) return 0;
    BodyRecord &rec = bit->second;

    ShapeRefC s = build_jolt_shape(world, *shape_desc);
    if (!s) return 0;

    uint64_t cid = world->next_collider_id++;
    ColliderRecord crec;
    crec.id = cid;
    crec.body_handle = body_handle;
    crec.collider_entity = (collider_entity_u64 != 0) ? collider_entity_u64 : rec.entity_u64;
    crec.shape_desc = *shape_desc;
    crec.shape_ref = s;
    if (local_pos) std::memcpy(crec.local_pos, local_pos, 12);
    if (local_rot) std::memcpy(crec.local_rot, local_rot, 16);
    crec.friction = friction;
    crec.restitution = restitution;
    crec.is_sensor = is_sensor;
    crec.layers = LayerPair{layer_memberships, layer_filters};

    if (is_sensor) {
        BodyInterface &bi = world->physics_system.GetBodyInterface();
        RVec3 p(0, 0, 0);
        Quat q = Quat::sIdentity();
        if (bi.IsAdded(rec.body_id)) {
            bi.GetPositionAndRotation(rec.body_id, p, q);
        }
        RVec3 world_pos = p + RVec3(q * to_vec3(crec.local_pos));
        Quat world_rot = q * normalize_quat(crec.local_rot);

        BodyCreationSettings aux_settings(
            s,
            world_pos,
            world_rot,
            rec.body_type == 1 ? EMotionType::Static : EMotionType::Kinematic,
            rec.body_type == 1 ? Layers::NON_MOVING : Layers::MOVING
        );
        aux_settings.mUserData = rec.entity_u64;
        aux_settings.mIsSensor = true;
        aux_settings.mCollideKinematicVsNonDynamic = true;
        aux_settings.mMotionQuality = EMotionQuality::LinearCast;
        aux_settings.mAllowSleeping = false;
        BodyID aux_id;
        if (rec.enabled) {
            aux_id = bi.CreateAndAddBody(aux_settings, rec.body_type == 1 ? EActivation::DontActivate : EActivation::Activate);
        } else {
            Body *aux_body = bi.CreateBody(aux_settings);
            if (!aux_body) return 0;
            aux_id = aux_body->GetID();
        }
        if (aux_id.IsInvalid()) return 0;

        crec.aux_sensor_body_id = aux_id;
        {
            std::lock_guard<std::mutex> aux_lock(world->aux_mutex);
            world->aux_body_to_collider[aux_id.GetIndexAndSequenceNumber()] = cid;
        }
        world->colliders[cid] = crec;
        rec.sensor_colliders.push_back(cid);
        world->broadphase_dirty = true;
    } else {
        world->colliders[cid] = crec;
        rec.solid_colliders.push_back(cid);
        rebuild_body_solid_shape_locked(world, rec);
    }
    return cid;
}

void jolt_world_destroy_collider(JoltWorld *world, uint64_t collider_id) {
    if (!world || collider_id == 0) return;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto cit = world->colliders.find(collider_id);
    if (cit == world->colliders.end()) return;
    ColliderRecord crec = cit->second;

    auto bit = world->bodies.find(crec.body_handle);
    if (bit != world->bodies.end()) {
        BodyRecord &rec = bit->second;
        if (crec.is_sensor && !crec.aux_sensor_body_id.IsInvalid()) {
            BodyInterface &bi = world->physics_system.GetBodyInterface();
            {
                std::lock_guard<std::mutex> aux_lock(world->aux_mutex);
                world->aux_body_to_collider.erase(crec.aux_sensor_body_id.GetIndexAndSequenceNumber());
            }
            if (bi.IsAdded(crec.aux_sensor_body_id)) bi.RemoveBody(crec.aux_sensor_body_id);
            bi.DestroyBody(crec.aux_sensor_body_id);
            auto &vec = rec.sensor_colliders;
            vec.erase(std::remove(vec.begin(), vec.end(), collider_id), vec.end());
            world->colliders.erase(cit);
        } else {
            auto &vec = rec.solid_colliders;
            vec.erase(std::remove(vec.begin(), vec.end(), collider_id), vec.end());
            world->colliders.erase(cit);
            rebuild_body_solid_shape_locked(world, rec);
        }
    } else {
        world->colliders.erase(cit);
    }
}

bool jolt_world_update_collider(
    JoltWorld *world,
    uint64_t collider_id,
    bool has_shape,
    const JoltShapeDesc *shape_desc,
    const float local_pos[3],
    const float local_rot[4],
    float friction,
    float restitution,
    bool is_sensor,
    uint32_t layer_memberships,
    uint32_t layer_filters
) {
    if (!world || collider_id == 0) return false;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto cit = world->colliders.find(collider_id);
    if (cit == world->colliders.end()) return false;
    ColliderRecord &crec = cit->second;
    auto bit = world->bodies.find(crec.body_handle);
    if (bit == world->bodies.end()) return false;
    BodyRecord &rec = bit->second;

    // Build/validate the new shape before mutating any state.
    ShapeRefC target_shape = crec.shape_ref;
    if (has_shape && shape_desc) {
        target_shape = build_jolt_shape(world, *shape_desc);
        if (!target_shape) return false;
    } else if (!target_shape) {
        target_shape = build_jolt_shape(world, crec.shape_desc);
        if (!target_shape) return false;
    }

    float new_pos[3]{crec.local_pos[0], crec.local_pos[1], crec.local_pos[2]};
    float new_rot[4]{crec.local_rot[0], crec.local_rot[1], crec.local_rot[2], crec.local_rot[3]};
    if (local_pos) std::memcpy(new_pos, local_pos, 12);
    if (local_rot) std::memcpy(new_rot, local_rot, 16);

    const bool was_sensor = crec.is_sensor && !crec.aux_sensor_body_id.IsInvalid();

    if (!was_sensor && is_sensor && !crec.is_primary_inline) {
        // Prepare auxiliary sensor body before removing the old solid subshape.
        BodyInterface &bi = world->physics_system.GetBodyInterface();
        RVec3 p(0, 0, 0);
        Quat q = Quat::sIdentity();
        if (bi.IsAdded(rec.body_id)) bi.GetPositionAndRotation(rec.body_id, p, q);
        RVec3 world_pos = p + RVec3(q * to_vec3(new_pos));
        Quat world_rot = q * normalize_quat(new_rot);
        BodyCreationSettings aux_settings(
            target_shape, world_pos, world_rot,
            rec.body_type == 1 ? EMotionType::Static : EMotionType::Kinematic,
            rec.body_type == 1 ? Layers::NON_MOVING : Layers::MOVING
        );
        aux_settings.mUserData = rec.entity_u64;
        aux_settings.mIsSensor = true;
        aux_settings.mCollideKinematicVsNonDynamic = true;
        aux_settings.mMotionQuality = EMotionQuality::LinearCast;
        aux_settings.mAllowSleeping = false;
        BodyID aux_id;
        if (rec.enabled) {
            aux_id = bi.CreateAndAddBody(aux_settings, rec.body_type == 1 ? EActivation::DontActivate : EActivation::Activate);
        } else {
            Body *aux_body = bi.CreateBody(aux_settings);
            if (!aux_body) return false;
            aux_id = aux_body->GetID();
        }
        if (aux_id.IsInvalid()) return false;

        if (has_shape && shape_desc) crec.shape_desc = *shape_desc;
        crec.shape_ref = target_shape;
        std::memcpy(crec.local_pos, new_pos, 12);
        std::memcpy(crec.local_rot, new_rot, 16);
        crec.friction = friction;
        crec.restitution = restitution;
        crec.is_sensor = is_sensor;
        crec.layers = LayerPair{layer_memberships, layer_filters};
        crec.aux_sensor_body_id = aux_id;
        {
            std::lock_guard<std::mutex> aux_lock(world->aux_mutex);
            world->aux_body_to_collider[aux_id.GetIndexAndSequenceNumber()] = collider_id;
        }
        auto &svec = rec.solid_colliders;
        svec.erase(std::remove(svec.begin(), svec.end(), collider_id), svec.end());
        rec.sensor_colliders.push_back(collider_id);
        rebuild_body_solid_shape_locked(world, rec);
        world->broadphase_dirty = true;
        return true;
    }

    if (has_shape && shape_desc) crec.shape_desc = *shape_desc;
    crec.shape_ref = target_shape;
    std::memcpy(crec.local_pos, new_pos, 12);
    std::memcpy(crec.local_rot, new_rot, 16);
    crec.friction = friction;
    crec.restitution = restitution;
    crec.is_sensor = is_sensor;
    crec.layers = LayerPair{layer_memberships, layer_filters};

    if (was_sensor && !is_sensor) {
        BodyInterface &bi = world->physics_system.GetBodyInterface();
        {
            std::lock_guard<std::mutex> aux_lock(world->aux_mutex);
            world->aux_body_to_collider.erase(crec.aux_sensor_body_id.GetIndexAndSequenceNumber());
        }
        if (bi.IsAdded(crec.aux_sensor_body_id)) bi.RemoveBody(crec.aux_sensor_body_id);
        bi.DestroyBody(crec.aux_sensor_body_id);
        crec.aux_sensor_body_id = BodyID();
        auto &svec = rec.sensor_colliders;
        svec.erase(std::remove(svec.begin(), svec.end(), collider_id), svec.end());
        rec.solid_colliders.push_back(collider_id);
        rebuild_body_solid_shape_locked(world, rec);
    } else if (was_sensor && is_sensor) {
        BodyInterface &bi = world->physics_system.GetBodyInterface();
        bi.SetShape(crec.aux_sensor_body_id, target_shape, false, EActivation::DontActivate);
        RVec3 p(0, 0, 0);
        Quat q = Quat::sIdentity();
        if (bi.IsAdded(rec.body_id)) bi.GetPositionAndRotation(rec.body_id, p, q);
        sync_aux_sensor_pose_locked(world, rec, p, q);
        world->broadphase_dirty = true;
    } else {
        rebuild_body_solid_shape_locked(world, rec);
    }
    return true;
}

// -----------------------------------------------------------------------------
// Pose, Velocity, Forces, Sleep, State
// -----------------------------------------------------------------------------

void jolt_world_set_transform(JoltWorld *world, uint64_t body_handle, const float pos[3], const float rot_quat[4]) {
    if (!world || body_handle == 0) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    RVec3 rp(pos[0], pos[1], pos[2]);
    Quat rq = normalize_quat(rot_quat);
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    bi.SetPositionAndRotation(id, rp, rq, EActivation::Activate);

    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto bit = world->bodies.find(body_handle);
    if (bit != world->bodies.end()) {
        sync_aux_sensor_pose_locked(world, bit->second, rp, rq);
    }
}

void jolt_world_move_kinematic(JoltWorld *world, uint64_t body_handle, const float pos[3], const float rot_quat[4], float dt) {
    if (!world || body_handle == 0) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    RVec3 rp(pos[0], pos[1], pos[2]);
    Quat rq = normalize_quat(rot_quat);
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    if (dt > 0.0f) {
        bi.MoveKinematic(id, rp, rq, dt);
    } else {
        bi.SetPositionAndRotation(id, rp, rq, EActivation::Activate);
    }
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto bit = world->bodies.find(body_handle);
    if (bit != world->bodies.end()) {
        if (dt > 0.0f) {
            for (uint64_t cid : bit->second.sensor_colliders) {
                auto cit = world->colliders.find(cid);
                if (cit == world->colliders.end()) continue;
                const ColliderRecord &crec = cit->second;
                if (crec.aux_sensor_body_id.IsInvalid() || !bi.IsAdded(crec.aux_sensor_body_id)) continue;
                RVec3 world_pos = rp + RVec3(rq * to_vec3(crec.local_pos));
                Quat world_rot = rq * normalize_quat(crec.local_rot);
                bi.MoveKinematic(crec.aux_sensor_body_id, world_pos, world_rot, dt);
            }
        } else {
            sync_aux_sensor_pose_locked(world, bit->second, rp, rq);
        }
    }
}

bool jolt_world_get_transform(JoltWorld *world, uint64_t body_handle, float out_pos[3], float out_quat[4]) {
    if (!world || body_handle == 0) return false;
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
    if (!world || body_handle == 0) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    bi.SetLinearAndAngularVelocity(id, to_vec3(vel), to_vec3(ang_vel));
}

bool jolt_world_get_velocity(JoltWorld *world, uint64_t body_handle, float out_vel[3], float out_ang_vel[3]) {
    if (!world || body_handle == 0) return false;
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
    if (!world || body_handle == 0) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    if (force && (force[0] != 0.0f || force[1] != 0.0f || force[2] != 0.0f)) {
        bi.AddForce(id, to_vec3(force));
    }
    if (torque && (torque[0] != 0.0f || torque[1] != 0.0f || torque[2] != 0.0f)) {
        bi.AddTorque(id, to_vec3(torque));
    }
}

void jolt_world_apply_impulse(JoltWorld *world, uint64_t body_handle, const float impulse[3], const float angular_impulse[3]) {
    if (!world || body_handle == 0) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    if (impulse && (impulse[0] != 0.0f || impulse[1] != 0.0f || impulse[2] != 0.0f)) {
        bi.AddImpulse(id, to_vec3(impulse));
    }
    if (angular_impulse && (angular_impulse[0] != 0.0f || angular_impulse[1] != 0.0f || angular_impulse[2] != 0.0f)) {
        bi.AddAngularImpulse(id, to_vec3(angular_impulse));
    }
}

void jolt_world_apply_force_at_point(JoltWorld *world, uint64_t body_handle, const float force[3], const float point[3]) {
    if (!world || body_handle == 0 || !force || !point) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    bi.AddForce(id, to_vec3(force), RVec3(point[0], point[1], point[2]));
}

void jolt_world_apply_impulse_at_point(JoltWorld *world, uint64_t body_handle, const float impulse[3], const float point[3]) {
    if (!world || body_handle == 0 || !impulse || !point) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    bi.AddImpulse(id, to_vec3(impulse), RVec3(point[0], point[1], point[2]));
}

void jolt_world_apply_torque(JoltWorld *world, uint64_t body_handle, const float torque[3]) {
    if (!world || body_handle == 0 || !torque) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    bi.AddTorque(id, to_vec3(torque));
}

bool jolt_world_get_point_velocity(JoltWorld *world, uint64_t body_handle, const float point[3], float out_vel[3]) {
    if (!world || body_handle == 0 || !point || !out_vel) return false;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return false;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    if (!bi.IsAdded(id)) return false;
    Vec3 v = bi.GetPointVelocity(id, RVec3(point[0], point[1], point[2]));
    out_vel[0] = v.GetX();
    out_vel[1] = v.GetY();
    out_vel[2] = v.GetZ();
    return true;
}

void jolt_world_set_mass_properties(
    JoltWorld *world,
    uint64_t body_handle,
    float mass,
    const float center_of_mass[3],
    bool has_inertia_diagonal,
    const float inertia_diagonal[3]
) {
    if (!world || body_handle == 0) return;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto bit = world->bodies.find(body_handle);
    if (bit == world->bodies.end()) return;
    BodyRecord &rec = bit->second;
    rec.mass = mass;
    if (center_of_mass) std::memcpy(rec.center_of_mass, center_of_mass, 12);
    rec.has_inertia_diagonal = has_inertia_diagonal;
    if (has_inertia_diagonal && inertia_diagonal) std::memcpy(rec.inertia_diagonal, inertia_diagonal, 12);

    BodyLockWrite body_lock(world->physics_system.GetBodyLockInterface(), rec.body_id);
    if (body_lock.Succeeded()) {
        apply_mass_properties_to_body(body_lock.GetBody(), rec);
    }
}

void jolt_world_sleep(JoltWorld *world, uint64_t body_handle) {
    if (!world || body_handle == 0) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    world->physics_system.GetBodyInterface().DeactivateBody(id);
}

void jolt_world_wake_up(JoltWorld *world, uint64_t body_handle) {
    if (!world || body_handle == 0) return;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return;
    world->physics_system.GetBodyInterface().ActivateBody(id);
}

bool jolt_world_is_sleeping(JoltWorld *world, uint64_t body_handle, bool *out_sleeping) {
    if (!world || body_handle == 0 || !out_sleeping) return false;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return false;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    if (!bi.IsAdded(id)) return false;
    *out_sleeping = !bi.IsActive(id);
    return true;
}

bool jolt_world_get_body_bounds(JoltWorld *world, uint64_t body_handle, float out_min[3], float out_max[3]) {
    if (!world || body_handle == 0 || !out_min || !out_max) return false;
    BodyID id = decode_handle(body_handle);
    if (id.IsInvalid()) return false;
    BodyLockRead lock(world->physics_system.GetBodyLockInterface(), id);
    if (!lock.Succeeded()) return false;
    AABox box = lock.GetBody().GetWorldSpaceBounds();
    out_min[0] = box.mMin.GetX();
    out_min[1] = box.mMin.GetY();
    out_min[2] = box.mMin.GetZ();
    out_max[0] = box.mMax.GetX();
    out_max[1] = box.mMax.GetY();
    out_max[2] = box.mMax.GetZ();
    return true;
}

void jolt_world_set_body_enabled(JoltWorld *world, uint64_t body_handle, bool enabled) {
    if (!world || body_handle == 0) return;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto bit = world->bodies.find(body_handle);
    if (bit == world->bodies.end()) return;
    BodyRecord &rec = bit->second;
    if (rec.enabled == enabled) return;
    rec.enabled = enabled;
    BodyInterface &bi = world->physics_system.GetBodyInterface();
    if (enabled) {
        if (!bi.IsAdded(rec.body_id)) {
            bi.AddBody(rec.body_id, rec.body_type == 1 ? EActivation::DontActivate : EActivation::Activate);
            world->broadphase_dirty = true;
        }
        RVec3 p(0, 0, 0);
        Quat q = Quat::sIdentity();
        bi.GetPositionAndRotation(rec.body_id, p, q);
        for (uint64_t cid : rec.sensor_colliders) {
            auto cit = world->colliders.find(cid);
            if (cit == world->colliders.end() || cit->second.aux_sensor_body_id.IsInvalid()) continue;
            BodyID aux = cit->second.aux_sensor_body_id;
            if (!bi.IsAdded(aux)) {
                bi.AddBody(aux, rec.body_type == 1 ? EActivation::DontActivate : EActivation::Activate);
                world->broadphase_dirty = true;
            }
        }
        sync_aux_sensor_pose_locked(world, rec, p, q);
    } else {
        if (bi.IsAdded(rec.body_id)) {
            bi.RemoveBody(rec.body_id);
        }
        for (uint64_t cid : rec.sensor_colliders) {
            auto cit = world->colliders.find(cid);
            if (cit == world->colliders.end() || cit->second.aux_sensor_body_id.IsInvalid()) continue;
            BodyID aux = cit->second.aux_sensor_body_id;
            if (bi.IsAdded(aux)) {
                bi.RemoveBody(aux);
            }
        }
    }
}

bool jolt_world_get_body_state(JoltWorld *world, uint64_t body_handle, JoltBodyState *out_state) {
    if (!world || body_handle == 0 || !out_state) return false;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto bit = world->bodies.find(body_handle);
    if (bit == world->bodies.end()) return false;
    const BodyRecord &rec = bit->second;
    out_state->is_enabled = rec.enabled;
    BodyLockRead body_lock(world->physics_system.GetBodyLockInterface(), rec.body_id);
    if (!body_lock.Succeeded()) return false;
    const Body &body = body_lock.GetBody();
    RVec3 p = body.GetPosition();
    Quat q = body.GetRotation();
    Vec3 v = body.GetLinearVelocity();
    Vec3 av = body.GetAngularVelocity();
    out_state->pos[0] = static_cast<float>(p.GetX());
    out_state->pos[1] = static_cast<float>(p.GetY());
    out_state->pos[2] = static_cast<float>(p.GetZ());
    out_state->rot[0] = q.GetX();
    out_state->rot[1] = q.GetY();
    out_state->rot[2] = q.GetZ();
    out_state->rot[3] = q.GetW();
    out_state->linear_vel[0] = v.GetX();
    out_state->linear_vel[1] = v.GetY();
    out_state->linear_vel[2] = v.GetZ();
    out_state->angular_vel[0] = av.GetX();
    out_state->angular_vel[1] = av.GetY();
    out_state->angular_vel[2] = av.GetZ();
    out_state->is_sleeping = !body.IsActive();
    return true;
}

// -----------------------------------------------------------------------------
// Step
// -----------------------------------------------------------------------------

bool jolt_world_step(JoltWorld *world, float dt, const float gravity[3]) {
    if (!world || dt <= 0.0f) return false;
    if (world->broadphase_dirty) {
        world->physics_system.OptimizeBroadPhase();
        world->broadphase_dirty = false;
    }
    {
        std::lock_guard<std::mutex> lock(world->state_mutex);
        sync_aux_sensors_pre_step_locked(world, dt);
    }
    world->physics_system.SetGravity(Vec3(gravity[0], gravity[1], gravity[2]));
    int collision_steps = (dt > (1.0f / 55.0f)) ? std::min(4, std::max(1, static_cast<int>(std::ceil(dt / (1.0f / 60.0f))))) : 1;
    EPhysicsUpdateError err = world->physics_system.Update(dt, collision_steps, &world->temp_allocator, &world->job_system);
    if (err != EPhysicsUpdateError::None) return false;

    std::lock_guard<std::mutex> lock(world->state_mutex);
    sync_all_aux_sensors_locked(world);

    // Check breakable joints
    for (auto &kv : world->joints) {
        JointRecord &jr = kv.second;
        if (jr.broken || !jr.constraint) continue;
        if (!jr.has_break_force && !jr.has_break_torque) continue;

        float force = 0.0f;
        float torque = 0.0f;
        switch (jr.kind) {
        case 0: {
            auto *c = static_cast<FixedConstraint *>(jr.constraint.GetPtr());
            force = c->GetTotalLambdaPosition().Length() / dt;
            torque = c->GetTotalLambdaRotation().Length() / dt;
            break;
        }
        case 1: {
            auto *c = static_cast<HingeConstraint *>(jr.constraint.GetPtr());
            force = c->GetTotalLambdaPosition().Length() / dt;
            torque = c->GetTotalLambdaRotation().Length() / dt;
            break;
        }
        case 2: {
            auto *c = static_cast<SliderConstraint *>(jr.constraint.GetPtr());
            force = c->GetTotalLambdaPosition().Length() / dt;
            torque = c->GetTotalLambdaRotation().Length() / dt;
            break;
        }
        case 3: {
            if (jr.constraint->GetSubType() == EConstraintSubType::Cone) {
                auto *c = static_cast<ConeConstraint *>(jr.constraint.GetPtr());
                torque = std::abs(c->GetTotalLambdaRotation()) / dt;
            } else {
                auto *c = static_cast<PointConstraint *>(jr.constraint.GetPtr());
                force = c->GetTotalLambdaPosition().Length() / dt;
            }
            break;
        }
        case 4: {
            auto *c = static_cast<DistanceConstraint *>(jr.constraint.GetPtr());
            force = std::abs(c->GetTotalLambdaPosition()) / dt;
            break;
        }
        default:
            break;
        }

        if ((jr.has_break_force && force > jr.break_force) ||
            (jr.has_break_torque && torque > jr.break_torque)) {
            jr.broken = true;
            jr.constraint->SetEnabled(false);
            if (!jr.collide_connected) {
                uint64_t pk = make_body_pair_key(
                    jr.body_a_id.GetIndexAndSequenceNumber(),
                    jr.body_b_id.GetIndexAndSequenceNumber()
                );
                auto pit = world->disabled_pair_counts.find(pk);
                if (pit != world->disabled_pair_counts.end()) {
                    if (pit->second <= 1) world->disabled_pair_counts.erase(pit);
                    else pit->second -= 1;
                }
            }
            JoltCollisionEvent ev{};
            ev.entity_a = jr.entity_a;
            ev.entity_b = jr.entity_b;
            ev.collider_entity_a = jr.entity_a;
            ev.collider_entity_b = jr.entity_b;
            ev.kind = 3; // joint_broken
            std::lock_guard<std::mutex> ev_lock(world->events_mutex);
            world->pending_events.push_back(ev);
        }
    }

    return true;
}

// -----------------------------------------------------------------------------
// Spatial Queries
// -----------------------------------------------------------------------------

bool jolt_world_raycast(
    JoltWorld *world,
    const float origin[3],
    const float dir[3],
    float max_distance,
    const JoltQueryFilter *filter,
    JoltRaycastHit *out_hit
) {
    if (!world || max_distance <= 0.0f || !out_hit) return false;
    if (world->broadphase_dirty) {
        world->physics_system.OptimizeBroadPhase();
        world->broadphase_dirty = false;
    }
    Vec3 d = to_vec3(dir);
    float len = d.Length();
    if (len <= 1e-6f) return false;
    Vec3 dir_norm = d / len;

    RRayCast ray(RVec3(origin[0], origin[1], origin[2]), dir_norm * max_distance);
    RayCastSettings rc_settings;
    FilteredCastRayCollector collector(world, filter, true);
    BroadPhaseLayerFilter bp_filter;
    ObjectLayerFilter obj_filter;

    std::lock_guard<std::mutex> lock(world->state_mutex);
    QueryBodyFilterImpl body_filter(world, filter);
    world->physics_system.GetNarrowPhaseQuery().CastRay(ray, rc_settings, collector, bp_filter, obj_filter, body_filter);
    if (!collector.has_best) return false;

    const RayCastResult &hit = collector.best_hit;
    BodyLockRead body_lock(world->physics_system.GetBodyLockInterface(), hit.mBodyID);
    if (!body_lock.Succeeded()) return false;
    RVec3 hit_pos = ray.GetPointOnRay(hit.mFraction);
    Vec3 normal = body_lock.GetBody().GetWorldSpaceSurfaceNormal(hit.mSubShapeID2, hit_pos);

    out_hit->entity = collector.best_p.body_entity;
    out_hit->collider_entity = collector.best_p.collider_entity;
    out_hit->distance = hit.mFraction * max_distance;
    out_hit->point[0] = static_cast<float>(hit_pos.GetX());
    out_hit->point[1] = static_cast<float>(hit_pos.GetY());
    out_hit->point[2] = static_cast<float>(hit_pos.GetZ());
    out_hit->normal[0] = normal.GetX();
    out_hit->normal[1] = normal.GetY();
    out_hit->normal[2] = normal.GetZ();
    return true;
}

size_t jolt_world_raycast_all(
    JoltWorld *world,
    const float origin[3],
    const float dir[3],
    float max_distance,
    const JoltQueryFilter *filter,
    JoltRaycastHit *out_hits,
    size_t out_cap,
    bool *out_truncated
) {
    if (out_truncated) *out_truncated = false;
    if (!world || max_distance <= 0.0f) return 0;
    if (world->broadphase_dirty) {
        world->physics_system.OptimizeBroadPhase();
        world->broadphase_dirty = false;
    }
    Vec3 d = to_vec3(dir);
    float len = d.Length();
    if (len <= 1e-6f) return 0;
    Vec3 dir_norm = d / len;

    RRayCast ray(RVec3(origin[0], origin[1], origin[2]), dir_norm * max_distance);
    RayCastSettings rc_settings;
    FilteredCastRayCollector collector(world, filter, false);
    BroadPhaseLayerFilter bp_filter;
    ObjectLayerFilter obj_filter;

    std::lock_guard<std::mutex> lock(world->state_mutex);
    QueryBodyFilterImpl body_filter(world, filter);
    world->physics_system.GetNarrowPhaseQuery().CastRay(ray, rc_settings, collector, bp_filter, obj_filter, body_filter);

    std::sort(collector.all_hits.begin(), collector.all_hits.end(),
        [](const auto &a, const auto &b) { return a.first.mFraction < b.first.mFraction; });

    size_t total = collector.all_hits.size();
    size_t written = std::min(total, out_cap);
    if (out_truncated) *out_truncated = (total > out_cap);
    for (size_t i = 0; i < written; ++i) {
        const RayCastResult &hit = collector.all_hits[i].first;
        const ResolvedParticipant &p = collector.all_hits[i].second;
        RVec3 hit_pos = ray.GetPointOnRay(hit.mFraction);
        Vec3 normal = Vec3::sAxisY();
        BodyLockRead body_lock(world->physics_system.GetBodyLockInterface(), hit.mBodyID);
        if (body_lock.Succeeded()) {
            normal = body_lock.GetBody().GetWorldSpaceSurfaceNormal(hit.mSubShapeID2, hit_pos);
        }
        out_hits[i].entity = p.body_entity;
        out_hits[i].collider_entity = p.collider_entity;
        out_hits[i].distance = hit.mFraction * max_distance;
        out_hits[i].point[0] = static_cast<float>(hit_pos.GetX());
        out_hits[i].point[1] = static_cast<float>(hit_pos.GetY());
        out_hits[i].point[2] = static_cast<float>(hit_pos.GetZ());
        out_hits[i].normal[0] = normal.GetX();
        out_hits[i].normal[1] = normal.GetY();
        out_hits[i].normal[2] = normal.GetZ();
    }
    return written;
}

bool jolt_world_shape_cast(
    JoltWorld *world,
    const JoltShapeDesc *shape_desc,
    const float origin[3],
    const float rotation[4],
    const float dir[3],
    float max_distance,
    const JoltQueryFilter *filter,
    JoltRaycastHit *out_hit
) {
    if (!world || !shape_desc || max_distance <= 0.0f || !out_hit) return false;
    if (world->broadphase_dirty) {
        world->physics_system.OptimizeBroadPhase();
        world->broadphase_dirty = false;
    }
    Vec3 d = to_vec3(dir);
    float len = d.Length();
    if (len <= 1e-6f) return false;
    Vec3 dir_norm = d / len;

    std::lock_guard<std::mutex> lock(world->state_mutex);
    ShapeRefC shape = build_jolt_shape(world, *shape_desc);
    if (!shape) return false;

    RMat44 start = RMat44::sRotationTranslation(normalize_quat(rotation), RVec3(origin[0], origin[1], origin[2]));
    RShapeCast shape_cast = RShapeCast::sFromWorldTransform(shape, Vec3::sOne(), start, dir_norm * max_distance);
    ShapeCastSettings settings;
    FilteredCastShapeCollector collector(world, filter, true);
    BroadPhaseLayerFilter bp_filter;
    ObjectLayerFilter obj_filter;
    QueryBodyFilterImpl body_filter(world, filter);

    world->physics_system.GetNarrowPhaseQuery().CastShape(
        shape_cast, settings, RVec3::sZero(), collector, bp_filter, obj_filter, body_filter
    );
    if (!collector.has_best) return false;

    const ShapeCastResult &hit = collector.best_hit;
    Vec3 normal = -hit.mPenetrationAxis;
    float nlen = normal.Length();
    if (nlen > 1e-6f) normal /= nlen; else normal = Vec3::sAxisY();

    out_hit->entity = collector.best_p.body_entity;
    out_hit->collider_entity = collector.best_p.collider_entity;
    out_hit->distance = hit.mFraction * max_distance;
    out_hit->point[0] = hit.mContactPointOn2.GetX();
    out_hit->point[1] = hit.mContactPointOn2.GetY();
    out_hit->point[2] = hit.mContactPointOn2.GetZ();
    out_hit->normal[0] = normal.GetX();
    out_hit->normal[1] = normal.GetY();
    out_hit->normal[2] = normal.GetZ();
    return true;
}

size_t jolt_world_shape_cast_all(
    JoltWorld *world,
    const JoltShapeDesc *shape_desc,
    const float origin[3],
    const float rotation[4],
    const float dir[3],
    float max_distance,
    const JoltQueryFilter *filter,
    JoltRaycastHit *out_hits,
    size_t out_cap,
    bool *out_truncated
) {
    if (out_truncated) *out_truncated = false;
    if (!world || !shape_desc || max_distance <= 0.0f) return 0;
    if (world->broadphase_dirty) {
        world->physics_system.OptimizeBroadPhase();
        world->broadphase_dirty = false;
    }
    Vec3 d = to_vec3(dir);
    float len = d.Length();
    if (len <= 1e-6f) return 0;
    Vec3 dir_norm = d / len;

    std::lock_guard<std::mutex> lock(world->state_mutex);
    ShapeRefC shape = build_jolt_shape(world, *shape_desc);
    if (!shape) return 0;

    RMat44 start = RMat44::sRotationTranslation(normalize_quat(rotation), RVec3(origin[0], origin[1], origin[2]));
    RShapeCast shape_cast = RShapeCast::sFromWorldTransform(shape, Vec3::sOne(), start, dir_norm * max_distance);
    ShapeCastSettings settings;
    FilteredCastShapeCollector collector(world, filter, false);
    BroadPhaseLayerFilter bp_filter;
    ObjectLayerFilter obj_filter;
    QueryBodyFilterImpl body_filter(world, filter);

    world->physics_system.GetNarrowPhaseQuery().CastShape(
        shape_cast, settings, RVec3::sZero(), collector, bp_filter, obj_filter, body_filter
    );

    std::sort(collector.all_hits.begin(), collector.all_hits.end(),
        [](const auto &a, const auto &b) { return a.first.mFraction < b.first.mFraction; });

    size_t total = collector.all_hits.size();
    size_t written = std::min(total, out_cap);
    if (out_truncated) *out_truncated = (total > out_cap);
    for (size_t i = 0; i < written; ++i) {
        const ShapeCastResult &hit = collector.all_hits[i].first;
        const ResolvedParticipant &p = collector.all_hits[i].second;
        Vec3 normal = -hit.mPenetrationAxis;
        float nlen = normal.Length();
        if (nlen > 1e-6f) normal /= nlen; else normal = Vec3::sAxisY();

        out_hits[i].entity = p.body_entity;
        out_hits[i].collider_entity = p.collider_entity;
        out_hits[i].distance = hit.mFraction * max_distance;
        out_hits[i].point[0] = hit.mContactPointOn2.GetX();
        out_hits[i].point[1] = hit.mContactPointOn2.GetY();
        out_hits[i].point[2] = hit.mContactPointOn2.GetZ();
        out_hits[i].normal[0] = normal.GetX();
        out_hits[i].normal[1] = normal.GetY();
        out_hits[i].normal[2] = normal.GetZ();
    }
    return written;
}

static size_t overlap_shape_impl(
    JoltWorld *world,
    const Shape *shape,
    const float position[3],
    const float rotation[4],
    const JoltQueryFilter *filter,
    JoltOverlapHit *out_hits,
    size_t out_cap,
    bool *out_truncated
) {
    if (out_truncated) *out_truncated = false;
    if (!world || !shape || !position) return 0;
    if (world->broadphase_dirty) {
        world->physics_system.OptimizeBroadPhase();
        world->broadphase_dirty = false;
    }
    RMat44 xf = RMat44::sRotationTranslation(normalize_quat(rotation), RVec3(position[0], position[1], position[2]));
    xf = xf.PreTranslated(shape->GetCenterOfMass());
    CollideShapeSettings settings;
    FilteredOverlapCollector collector(world, filter, false);
    BroadPhaseLayerFilter bp_filter;
    ObjectLayerFilter obj_filter;
    QueryBodyFilterImpl body_filter(world, filter);

    world->physics_system.GetNarrowPhaseQuery().CollideShape(
        shape, Vec3::sOne(), xf, settings, RVec3::sZero(), collector, bp_filter, obj_filter, body_filter
    );

    size_t total = collector.hits.size();
    size_t written = std::min(total, out_cap);
    if (out_truncated) *out_truncated = (total > out_cap);
    for (size_t i = 0; i < written; ++i) {
        out_hits[i] = collector.hits[i];
    }
    return written;
}

size_t jolt_world_overlap_sphere(
    JoltWorld *world,
    const float center[3],
    float radius,
    const JoltQueryFilter *filter,
    JoltOverlapHit *out_hits,
    size_t out_cap,
    bool *out_truncated
) {
    if (!world || radius <= 0.0f) return 0;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    ShapeRefC s = new SphereShape(std::max(0.01f, radius));
    const float id_rot[4] = {0, 0, 0, 1};
    return overlap_shape_impl(world, s, center, id_rot, filter, out_hits, out_cap, out_truncated);
}

size_t jolt_world_overlap_box(
    JoltWorld *world,
    const float center[3],
    const float half_extents[3],
    const float rotation[4],
    const JoltQueryFilter *filter,
    JoltOverlapHit *out_hits,
    size_t out_cap,
    bool *out_truncated
) {
    if (!world || !half_extents) return 0;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    ShapeRefC s = new BoxShape(Vec3(
        std::max(0.01f, half_extents[0]),
        std::max(0.01f, half_extents[1]),
        std::max(0.01f, half_extents[2])
    ));
    return overlap_shape_impl(world, s, center, rotation, filter, out_hits, out_cap, out_truncated);
}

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
) {
    if (!world || radius <= 0.0f) return 0;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    ShapeRefC s = new CapsuleShape(std::max(0.01f, half_height), std::max(0.01f, radius));
    return overlap_shape_impl(world, s, center, rotation, filter, out_hits, out_cap, out_truncated);
}

size_t jolt_world_overlap_shape(
    JoltWorld *world,
    const JoltShapeDesc *shape_desc,
    const float position[3],
    const float rotation[4],
    const JoltQueryFilter *filter,
    JoltOverlapHit *out_hits,
    size_t out_cap,
    bool *out_truncated
) {
    if (!world || !shape_desc) return 0;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    ShapeRefC s = build_jolt_shape(world, *shape_desc);
    if (!s) return 0;
    return overlap_shape_impl(world, s, position, rotation, filter, out_hits, out_cap, out_truncated);
}

bool jolt_world_closest_point(
    JoltWorld *world,
    const float point[3],
    float max_distance,
    const JoltQueryFilter *filter,
    JoltClosestPointResult *out_result
) {
    if (!world || !point || max_distance < 0.0f || !out_result) return false;
    if (world->broadphase_dirty) {
        world->physics_system.OptimizeBroadPhase();
        world->broadphase_dirty = false;
    }
    std::lock_guard<std::mutex> lock(world->state_mutex);
    ShapeRefC probe = new SphereShape(0.001f);
    RMat44 xf = RMat44::sTranslation(RVec3(point[0], point[1], point[2]));
    CollideShapeSettings settings;
    settings.mMaxSeparationDistance = max_distance;
    settings.mBackFaceMode = EBackFaceMode::CollideWithBackFaces;
    FilteredClosestPointCollector collector(world, filter, to_vec3(point));
    BroadPhaseLayerFilter bp_filter;
    ObjectLayerFilter obj_filter;
    QueryBodyFilterImpl body_filter(world, filter);

    world->physics_system.GetNarrowPhaseQuery().CollideShape(
        probe, Vec3::sOne(), xf, settings, RVec3::sZero(), collector, bp_filter, obj_filter, body_filter
    );
    if (!collector.has_best) return false;
    *out_result = collector.best_res;
    return true;
}

bool jolt_world_intersects(
    JoltWorld *world,
    const JoltShapeDesc *shape_desc,
    const float position[3],
    const float rotation[4],
    const JoltQueryFilter *filter
) {
    if (!world || !shape_desc || !position) return false;
    if (world->broadphase_dirty) {
        world->physics_system.OptimizeBroadPhase();
        world->broadphase_dirty = false;
    }
    std::lock_guard<std::mutex> lock(world->state_mutex);
    ShapeRefC shape = build_jolt_shape(world, *shape_desc);
    if (!shape) return false;

    RMat44 xf = RMat44::sRotationTranslation(normalize_quat(rotation), RVec3(position[0], position[1], position[2]));
    xf = xf.PreTranslated(shape->GetCenterOfMass());
    CollideShapeSettings settings;
    FilteredOverlapCollector collector(world, filter, true);
    BroadPhaseLayerFilter bp_filter;
    ObjectLayerFilter obj_filter;
    QueryBodyFilterImpl body_filter(world, filter);

    world->physics_system.GetNarrowPhaseQuery().CollideShape(
        shape, Vec3::sOne(), xf, settings, RVec3::sZero(), collector, bp_filter, obj_filter, body_filter
    );
    return collector.found_any;
}

// -----------------------------------------------------------------------------
// Events & Hooks
// -----------------------------------------------------------------------------

size_t jolt_world_drain_events(JoltWorld *world, JoltCollisionEvent *out_events, size_t out_cap) {
    if (!world || !out_events || out_cap == 0) return 0;
    std::lock_guard<std::mutex> lock(world->events_mutex);
    size_t n = std::min(world->pending_events.size(), out_cap);
    if (n > 0) {
        std::memcpy(out_events, world->pending_events.data(), n * sizeof(JoltCollisionEvent));
        world->pending_events.erase(world->pending_events.begin(), world->pending_events.begin() + n);
    }
    return n;
}

size_t jolt_world_clear_events(JoltWorld *world) {
    if (!world) return 0;
    std::lock_guard<std::mutex> lock(world->events_mutex);
    size_t n = world->pending_events.size();
    world->pending_events.clear();
    return n;
}

void jolt_world_set_hooks(JoltWorld *world, const JoltPhysicsHooks *hooks) {
    if (!world) return;
    std::lock_guard<std::mutex> lock(world->hooks_mutex);
    if (hooks) {
        world->hooks = *hooks;
    } else {
        world->hooks = {};
    }
}

// -----------------------------------------------------------------------------
// Joints
// -----------------------------------------------------------------------------

uint64_t jolt_world_create_joint(JoltWorld *world, uint64_t body_a_handle, uint64_t body_b_handle, const JoltJointDesc *desc) {
    if (!world || body_a_handle == 0 || body_b_handle == 0 || !desc) return 0;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it_a = world->bodies.find(body_a_handle);
    auto it_b = world->bodies.find(body_b_handle);
    if (it_a == world->bodies.end() || it_b == world->bodies.end()) return 0;

    BodyRecord &rec_a = it_a->second;
    BodyRecord &rec_b = it_b->second;

    Ref<TwoBodyConstraint> constraint;
    {
        BodyID ids[2] = { rec_a.body_id, rec_b.body_id };
        BodyLockMultiWrite multi_lock(world->physics_system.GetBodyLockInterface(), ids, 2);
        const Body *ba = multi_lock.GetBody(0);
        const Body *bb = multi_lock.GetBody(1);
        if (!ba || !bb) return 0;
        constraint = build_constraint(*ba, *bb, desc);
    }
    if (!constraint) return 0;

    world->physics_system.AddConstraint(constraint);
    uint64_t jid = world->next_joint_id++;
    JointRecord jr;
    jr.id = jid;
    jr.body_a_handle = body_a_handle;
    jr.body_b_handle = body_b_handle;
    jr.body_a_id = rec_a.body_id;
    jr.body_b_id = rec_b.body_id;
    jr.entity_a = rec_a.entity_u64;
    jr.entity_b = rec_b.entity_u64;
    jr.kind = desc->kind;
    jr.collide_connected = desc->collide_connected;
    jr.has_break_force = desc->has_break_force;
    jr.break_force = desc->break_force;
    jr.has_break_torque = desc->has_break_torque;
    jr.break_torque = desc->break_torque;
    jr.broken = false;
    jr.constraint = constraint;

    if (!jr.collide_connected) {
        uint64_t pk = make_body_pair_key(
            jr.body_a_id.GetIndexAndSequenceNumber(),
            jr.body_b_id.GetIndexAndSequenceNumber()
        );
        world->disabled_pair_counts[pk] += 1;
    }

    world->joints[jid] = std::move(jr);
    return jid;
}

void jolt_world_destroy_joint(JoltWorld *world, uint64_t joint_id) {
    if (!world || joint_id == 0) return;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto jit = world->joints.find(joint_id);
    if (jit == world->joints.end()) return;
    JointRecord &jr = jit->second;
    if (jr.constraint) {
        world->physics_system.RemoveConstraint(jr.constraint);
    }
    if (!jr.collide_connected && !jr.broken) {
        uint64_t pk = make_body_pair_key(
            jr.body_a_id.GetIndexAndSequenceNumber(),
            jr.body_b_id.GetIndexAndSequenceNumber()
        );
        auto pit = world->disabled_pair_counts.find(pk);
        if (pit != world->disabled_pair_counts.end()) {
            if (pit->second <= 1) world->disabled_pair_counts.erase(pit);
            else pit->second -= 1;
        }
    }
    world->joints.erase(jit);
}

bool jolt_world_update_joint(JoltWorld *world, uint64_t joint_id, const JoltJointDesc *desc) {
    if (!world || joint_id == 0 || !desc) return false;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto jit = world->joints.find(joint_id);
    if (jit == world->joints.end()) return false;
    JointRecord &jr = jit->second;

    Ref<TwoBodyConstraint> new_constraint;
    {
        BodyID ids[2] = { jr.body_a_id, jr.body_b_id };
        BodyLockMultiWrite multi_lock(world->physics_system.GetBodyLockInterface(), ids, 2);
        const Body *ba = multi_lock.GetBody(0);
        const Body *bb = multi_lock.GetBody(1);
        if (!ba || !bb) return false;
        new_constraint = build_constraint(*ba, *bb, desc);
    }
    if (!new_constraint) return false;

    if (jr.constraint) {
        world->physics_system.RemoveConstraint(jr.constraint);
    }
    if (!jr.collide_connected && !jr.broken) {
        uint64_t pk = make_body_pair_key(
            jr.body_a_id.GetIndexAndSequenceNumber(),
            jr.body_b_id.GetIndexAndSequenceNumber()
        );
        auto pit = world->disabled_pair_counts.find(pk);
        if (pit != world->disabled_pair_counts.end()) {
            if (pit->second <= 1) world->disabled_pair_counts.erase(pit);
            else pit->second -= 1;
        }
    }

    world->physics_system.AddConstraint(new_constraint);
    jr.kind = desc->kind;
    jr.collide_connected = desc->collide_connected;
    jr.has_break_force = desc->has_break_force;
    jr.break_force = desc->break_force;
    jr.has_break_torque = desc->has_break_torque;
    jr.break_torque = desc->break_torque;
    jr.broken = false;
    jr.constraint = new_constraint;

    if (!jr.collide_connected) {
        uint64_t pk = make_body_pair_key(
            jr.body_a_id.GetIndexAndSequenceNumber(),
            jr.body_b_id.GetIndexAndSequenceNumber()
        );
        world->disabled_pair_counts[pk] += 1;
    }
    return true;
}

bool jolt_world_is_joint_broken(JoltWorld *world, uint64_t joint_id, bool *out_broken) {
    if (!world || joint_id == 0 || !out_broken) return false;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto jit = world->joints.find(joint_id);
    if (jit == world->joints.end()) return false;
    *out_broken = jit->second.broken;
    return true;
}

// -----------------------------------------------------------------------------
// Debug Draw
// -----------------------------------------------------------------------------

size_t jolt_world_debug_draw(JoltWorld *world, JoltDebugLine *out_lines, size_t out_cap) {
    if (!world || !out_lines || out_cap == 0) return 0;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    size_t count = 0;

    for (const auto &kv : world->bodies) {
        if (count >= out_cap) break;
        const BodyRecord &rec = kv.second;
        if (!rec.enabled) continue;
        BodyLockRead body_lock(world->physics_system.GetBodyLockInterface(), rec.body_id);
        if (!body_lock.Succeeded()) continue;
        const Body &body = body_lock.GetBody();
        AABox box = body.GetWorldSpaceBounds();
        float color[4] = {0.2f, 1.0f, 0.3f, 1.0f};
        if (body.IsSensor()) {
            color[0] = 1.0f; color[1] = 0.5f; color[2] = 0.1f; color[3] = 1.0f;
        } else if (rec.body_type == 1) {
            color[0] = 0.4f; color[1] = 0.6f; color[2] = 1.0f; color[3] = 1.0f;
        } else if (rec.body_type == 2) {
            color[0] = 0.2f; color[1] = 0.9f; color[2] = 1.0f; color[3] = 1.0f;
        } else if (!body.IsActive()) {
            color[0] = 0.9f; color[1] = 0.9f; color[2] = 0.2f; color[3] = 1.0f;
        }
        emit_aabb_lines(box, color, out_lines, out_cap, count);

        for (uint64_t cid : rec.sensor_colliders) {
            if (count >= out_cap) break;
            auto cit = world->colliders.find(cid);
            if (cit == world->colliders.end() || cit->second.aux_sensor_body_id.IsInvalid()) continue;
            BodyLockRead aux_lock(world->physics_system.GetBodyLockInterface(), cit->second.aux_sensor_body_id);
            if (!aux_lock.Succeeded()) continue;
            const float scolor[4] = {1.0f, 0.5f, 0.1f, 1.0f};
            emit_aabb_lines(aux_lock.GetBody().GetWorldSpaceBounds(), scolor, out_lines, out_cap, count);
        }
    }

    BodyInterface &bi = world->physics_system.GetBodyInterface();
    for (const auto &kv : world->joints) {
        if (count >= out_cap) break;
        const JointRecord &jr = kv.second;
        if (!bi.IsAdded(jr.body_a_id) || !bi.IsAdded(jr.body_b_id)) continue;
        RVec3 pa = bi.GetPosition(jr.body_a_id);
        RVec3 pb = bi.GetPosition(jr.body_b_id);
        JoltDebugLine &l = out_lines[count++];
        l.start[0] = static_cast<float>(pa.GetX());
        l.start[1] = static_cast<float>(pa.GetY());
        l.start[2] = static_cast<float>(pa.GetZ());
        l.end[0] = static_cast<float>(pb.GetX());
        l.end[1] = static_cast<float>(pb.GetY());
        l.end[2] = static_cast<float>(pb.GetZ());
        if (jr.broken) {
            l.color[0] = 1.0f; l.color[1] = 0.1f; l.color[2] = 0.1f; l.color[3] = 1.0f;
        } else {
            l.color[0] = 1.0f; l.color[1] = 0.2f; l.color[2] = 0.8f; l.color[3] = 1.0f;
        }
    }

    return count;
}

// -----------------------------------------------------------------------------
// CharacterVirtual Controller
// -----------------------------------------------------------------------------

uint64_t jolt_character_create(JoltWorld *world, const JoltCharacterDesc *desc) {
    if (!world || !desc) return 0;
    std::lock_guard<std::mutex> lock(world->state_mutex);

    ShapeRefC shape = build_jolt_shape(world, desc->shape);
    if (!shape) return 0;

    CharacterVirtualSettings settings;
    settings.mShape = shape;
    settings.mUp = to_vec3(desc->up).NormalizedOr(Vec3::sAxisY());
    settings.mSupportingVolume = Plane(settings.mUp, 0.0f);
    settings.mMaxSlopeAngle = desc->max_slope_angle_rad > 0.0f ? desc->max_slope_angle_rad : DegreesToRadians(50.0f);
    settings.mMass = desc->mass > 0.0f ? desc->mass : 70.0f;
    settings.mMaxStrength = desc->max_strength > 0.0f ? desc->max_strength : 100.0f;
    settings.mCharacterPadding = desc->character_padding > 0.0f ? desc->character_padding : 0.02f;
    settings.mPredictiveContactDistance = desc->predictive_contact_distance > 0.0f ? desc->predictive_contact_distance : 0.1f;
    settings.mPenetrationRecoverySpeed = desc->penetration_recovery_speed > 0.0f ? desc->penetration_recovery_speed : 1.0f;
    settings.mShapeOffset = to_vec3(desc->shape_offset);
    if (desc->create_inner_body) {
        settings.mInnerBodyShape = shape;
        settings.mInnerBodyLayer = Layers::MOVING;
    }

    Ref<CharacterVirtual> ch = new CharacterVirtual(
        &settings,
        RVec3(desc->position[0], desc->position[1], desc->position[2]),
        normalize_quat(desc->rotation),
        desc->entity_u64,
        &world->physics_system
    );

    uint64_t id = world->next_char_id++;
    CharacterRecord rec;
    rec.id = id;
    rec.entity_u64 = desc->entity_u64;
    rec.layers.memberships = desc->layer_memberships;
    rec.layers.filters = desc->layer_filters;
    rec.character = ch;
    world->characters[id] = std::move(rec);
    return id;
}

namespace {

class CharacterLayerBodyFilter final : public BodyFilter {
public:
    const JoltWorld *world;
    LayerPair char_layers;

    CharacterLayerBodyFilter(const JoltWorld *w, LayerPair layers)
        : world(w), char_layers(layers) {}

    bool ShouldCollideLocked(const Body &inBody) const override {
        uint32_t bid_raw = inBody.GetID().GetIndexAndSequenceNumber();
        auto bit = world->jolt_body_to_handle.find(bid_raw);
        if (bit != world->jolt_body_to_handle.end()) {
            auto rec_it = world->bodies.find(bit->second);
            if (rec_it != world->bodies.end()) {
                const BodyRecord &rec = rec_it->second;
                LayerPair body_layers = rec.default_layers;
                if (!rec.solid_colliders.empty()) {
                    auto cit = world->colliders.find(rec.solid_colliders[0]);
                    if (cit != world->colliders.end()) {
                        body_layers = cit->second.layers;
                    }
                }
                return (char_layers.memberships & body_layers.filters) != 0 &&
                       (body_layers.memberships & char_layers.filters) != 0;
            }
        }
        return true;
    }
};

} // namespace

void jolt_character_destroy(JoltWorld *world, uint64_t char_id) {
    if (!world || char_id == 0) return;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end()) return;
    if (it->second.character) it->second.character->SetListener(nullptr);
    delete it->second.listener;
    world->characters.erase(it);
}

void jolt_character_update(
    JoltWorld *world,
    uint64_t char_id,
    float dt,
    const float gravity[3],
    const JoltCharacterUpdateSettings *settings
) {
    if (!world || char_id == 0 || dt <= 0.0f) return;
    if (world->broadphase_dirty) {
        world->physics_system.OptimizeBroadPhase();
        world->broadphase_dirty = false;
    }
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return;

    CharacterVirtual::ExtendedUpdateSettings ext;
    if (settings) {
        ext.mStickToFloorStepDown = to_vec3(settings->stick_to_floor_step_down);
        ext.mWalkStairsStepUp = to_vec3(settings->walk_stairs_step_up);
        ext.mWalkStairsMinStepForward = settings->walk_stairs_min_step_forward;
        ext.mWalkStairsStepForwardTest = settings->walk_stairs_step_forward_test;
        ext.mWalkStairsCosAngleForwardContact = settings->walk_stairs_cos_angle_forward_contact;
        ext.mWalkStairsStepDownExtra = to_vec3(settings->walk_stairs_step_down_extra);
    }

    DefaultBroadPhaseLayerFilter bp_filter(world->obj_vs_bp_filter, Layers::MOVING);
    DefaultObjectLayerFilter obj_filter(world->obj_pair_filter, Layers::MOVING);
    CharacterLayerBodyFilter body_filter(world, it->second.layers);
    ShapeFilter shape_filter;

    it->second.character->ExtendedUpdate(
        dt,
        to_vec3(gravity),
        ext,
        bp_filter,
        obj_filter,
        body_filter,
        shape_filter,
        world->temp_allocator
    );
}

void jolt_character_set_position(JoltWorld *world, uint64_t char_id, const float pos[3]) {
    if (!world || char_id == 0 || !pos) return;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return;
    it->second.character->SetPosition(RVec3(pos[0], pos[1], pos[2]));
}

bool jolt_character_get_position(JoltWorld *world, uint64_t char_id, float out_pos[3]) {
    if (!world || char_id == 0 || !out_pos) return false;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return false;
    RVec3 p = it->second.character->GetPosition();
    out_pos[0] = static_cast<float>(p.GetX());
    out_pos[1] = static_cast<float>(p.GetY());
    out_pos[2] = static_cast<float>(p.GetZ());
    return true;
}

void jolt_character_set_rotation(JoltWorld *world, uint64_t char_id, const float rot[4]) {
    if (!world || char_id == 0 || !rot) return;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return;
    it->second.character->SetRotation(normalize_quat(rot));
}

bool jolt_character_get_rotation(JoltWorld *world, uint64_t char_id, float out_rot[4]) {
    if (!world || char_id == 0 || !out_rot) return false;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return false;
    Quat q = it->second.character->GetRotation();
    out_rot[0] = q.GetX();
    out_rot[1] = q.GetY();
    out_rot[2] = q.GetZ();
    out_rot[3] = q.GetW();
    return true;
}

void jolt_character_set_linear_velocity(JoltWorld *world, uint64_t char_id, const float vel[3]) {
    if (!world || char_id == 0 || !vel) return;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return;
    it->second.character->SetLinearVelocity(to_vec3(vel));
}

bool jolt_character_get_linear_velocity(JoltWorld *world, uint64_t char_id, float out_vel[3]) {
    if (!world || char_id == 0 || !out_vel) return false;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return false;
    Vec3 v = it->second.character->GetLinearVelocity();
    out_vel[0] = v.GetX();
    out_vel[1] = v.GetY();
    out_vel[2] = v.GetZ();
    return true;
}

uint8_t jolt_character_get_ground_state(JoltWorld *world, uint64_t char_id) {
    if (!world || char_id == 0) return 3;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return 3;
    switch (it->second.character->GetGroundState()) {
    case CharacterBase::EGroundState::OnGround: return 0;
    case CharacterBase::EGroundState::OnSteepGround: return 1;
    case CharacterBase::EGroundState::NotSupported: return 2;
    case CharacterBase::EGroundState::InAir: return 3;
    }
    return 3;
}

bool jolt_character_get_ground_normal(JoltWorld *world, uint64_t char_id, float out_normal[3]) {
    if (!world || char_id == 0 || !out_normal) return false;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return false;
    Vec3 n = it->second.character->GetGroundNormal();
    out_normal[0] = n.GetX();
    out_normal[1] = n.GetY();
    out_normal[2] = n.GetZ();
    return true;
}

bool jolt_character_get_ground_position(JoltWorld *world, uint64_t char_id, float out_pos[3]) {
    if (!world || char_id == 0 || !out_pos) return false;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return false;
    RVec3 p = it->second.character->GetGroundPosition();
    out_pos[0] = static_cast<float>(p.GetX());
    out_pos[1] = static_cast<float>(p.GetY());
    out_pos[2] = static_cast<float>(p.GetZ());
    return true;
}

bool jolt_character_get_ground_velocity(JoltWorld *world, uint64_t char_id, float out_vel[3]) {
    if (!world || char_id == 0 || !out_vel) return false;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return false;
    Vec3 v = it->second.character->GetGroundVelocity();
    out_vel[0] = v.GetX();
    out_vel[1] = v.GetY();
    out_vel[2] = v.GetZ();
    return true;
}

uint64_t jolt_character_get_ground_entity(JoltWorld *world, uint64_t char_id) {
    if (!world || char_id == 0) return UINT64_MAX;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return UINT64_MAX;
    BodyID bid = it->second.character->GetGroundBodyID();
    if (bid.IsInvalid()) return UINT64_MAX;
    return it->second.character->GetGroundUserData();
}

bool jolt_character_set_shape(JoltWorld *world, uint64_t char_id, const JoltShapeDesc *shape_desc, float max_penetration_depth) {
    if (!world || char_id == 0 || !shape_desc) return false;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return false;
    ShapeRefC shape = build_jolt_shape(world, *shape_desc);
    if (!shape) return false;

    DefaultBroadPhaseLayerFilter bp_filter(world->obj_vs_bp_filter, Layers::MOVING);
    DefaultObjectLayerFilter obj_filter(world->obj_pair_filter, Layers::MOVING);
    CharacterLayerBodyFilter body_filter(world, it->second.layers);
    ShapeFilter shape_filter;

    bool ok = it->second.character->SetShape(
        shape,
        max_penetration_depth,
        bp_filter,
        obj_filter,
        body_filter,
        shape_filter,
        world->temp_allocator
    );
    if (ok && !it->second.character->GetInnerBodyID().IsInvalid()) {
        it->second.character->SetInnerBodyShape(shape);
    }
    return ok;
}

size_t jolt_character_get_contact_count(JoltWorld *world, uint64_t char_id) {
    if (!world || char_id == 0) return 0;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return 0;
    return it->second.character->GetActiveContacts().size();
}

bool jolt_character_get_contact(JoltWorld *world, uint64_t char_id, size_t index, JoltCharacterContactInfo *out_info) {
    if (!world || char_id == 0 || !out_info) return false;
    std::lock_guard<std::mutex> lock(world->state_mutex);
    auto it = world->characters.find(char_id);
    if (it == world->characters.end() || !it->second.character) return false;
    const auto &contacts = it->second.character->GetActiveContacts();
    if (index >= contacts.size()) return false;
    const CharacterContact &c = contacts[index];

    out_info->entity = c.mUserData;
    out_info->collider_entity = c.mUserData;
    if (!c.mBodyB.IsInvalid()) {
        BodyLockRead body_lock(world->physics_system.GetBodyLockInterface(), c.mBodyB);
        if (body_lock.Succeeded()) {
            ResolvedParticipant p = resolve_body_subshape_locked(world, body_lock.GetBody(), c.mSubShapeIDB);
            out_info->entity = p.body_entity;
            out_info->collider_entity = p.collider_entity;
        }
    }
    out_info->position[0] = static_cast<float>(c.mPosition.GetX());
    out_info->position[1] = static_cast<float>(c.mPosition.GetY());
    out_info->position[2] = static_cast<float>(c.mPosition.GetZ());
    out_info->linear_velocity[0] = c.mLinearVelocity.GetX();
    out_info->linear_velocity[1] = c.mLinearVelocity.GetY();
    out_info->linear_velocity[2] = c.mLinearVelocity.GetZ();
    out_info->contact_normal[0] = c.mContactNormal.GetX();
    out_info->contact_normal[1] = c.mContactNormal.GetY();
    out_info->contact_normal[2] = c.mContactNormal.GetZ();
    out_info->surface_normal[0] = c.mSurfaceNormal.GetX();
    out_info->surface_normal[1] = c.mSurfaceNormal.GetY();
    out_info->surface_normal[2] = c.mSurfaceNormal.GetZ();
    out_info->distance = c.mDistance;
    out_info->is_sensor = c.mIsSensorB;
    out_info->had_collision = c.mHadCollision;
    out_info->can_push_character = c.mCanPushCharacter;
    return true;
}

} // extern "C"
