//! Fixed-update and presentation systems for character controllers.

const std = @import("std");
const engine = @import("engine");
const scene = @import("scene");
const animation = @import("animation");
const components = @import("components.zig");
const movement = @import("movement.zig");
const grounding = @import("grounding.zig");
const service_mod = @import("controller_service.zig");

const CharacterController = components.CharacterController;
const CharacterEvent = components.CharacterEvent;
const CharacterMovementState = components.CharacterMovementState;
const CharacterStance = components.CharacterStance;
const CharacterTeleportRequest = components.CharacterTeleportRequest;
const MovementIntent = components.MovementIntent;
const CharacterService = service_mod.CharacterService;
const GlobalTransform3D = scene.incremental.GlobalTransform3D;
const LocalTransform3D = scene.incremental.LocalTransform3D;
const PresentationTransform3D = scene.incremental.PresentationTransform3D;

/// Owner ID stamped onto `PresentationTransform3D` when driven by `official.character`.
pub const CHARACTER_PRESENTATION_OWNER_ID: u64 = 2014;

/// System ordering anchor for intent ingestion (input/AI/cutscene writers run before simulation).
pub const SetIntent: []const u8 = "character.set_intent";
/// System ordering anchor for fixed-timestep character simulation.
pub const SetSimulate: []const u8 = "character.set_simulate";
/// System ordering anchor for syncing backend character poses to `LocalTransform3D`.
pub const SetSync: []const u8 = "character.set_sync";
/// System ordering anchor for render-frame interpolation / presentation updates.
pub const SetInterpolate: []const u8 = "character.set_interpolate";

fn transformPoint4(m: [16]f32, p: [3]f32) [3]f32 {
    return .{
        m[0] * p[0] + m[4] * p[1] + m[8] * p[2] + m[12],
        m[1] * p[0] + m[5] * p[1] + m[9] * p[2] + m[13],
        m[2] * p[0] + m[6] * p[1] + m[10] * p[2] + m[14],
    };
}

fn invertMat4(m: [16]f32) ?[16]f32 {
    var inv: [16]f32 = undefined;
    inv[0] = m[5] * m[10] * m[15] - m[5] * m[11] * m[14] - m[9] * m[6] * m[15] + m[9] * m[7] * m[14] + m[13] * m[6] * m[11] - m[13] * m[7] * m[10];
    inv[4] = -m[4] * m[10] * m[15] + m[4] * m[11] * m[14] + m[8] * m[6] * m[15] - m[8] * m[7] * m[14] - m[12] * m[6] * m[11] + m[12] * m[7] * m[10];
    inv[8] = m[4] * m[9] * m[15] - m[4] * m[11] * m[13] - m[8] * m[5] * m[15] + m[8] * m[7] * m[13] + m[12] * m[5] * m[11] - m[12] * m[7] * m[9];
    inv[12] = -m[4] * m[9] * m[14] + m[4] * m[10] * m[13] + m[8] * m[5] * m[14] - m[8] * m[6] * m[13] - m[12] * m[5] * m[10] + m[12] * m[6] * m[9];

    inv[1] = -m[1] * m[10] * m[15] + m[1] * m[11] * m[14] + m[9] * m[2] * m[15] - m[9] * m[3] * m[14] - m[13] * m[2] * m[11] + m[13] * m[3] * m[10];
    inv[5] = m[0] * m[10] * m[15] - m[0] * m[11] * m[14] - m[8] * m[2] * m[15] + m[8] * m[3] * m[14] + m[12] * m[2] * m[11] - m[12] * m[3] * m[10];
    inv[9] = -m[0] * m[9] * m[15] + m[0] * m[11] * m[13] + m[8] * m[1] * m[15] - m[8] * m[3] * m[13] - m[12] * m[1] * m[11] + m[12] * m[3] * m[9];
    inv[13] = m[0] * m[9] * m[14] - m[0] * m[10] * m[13] - m[8] * m[1] * m[14] + m[8] * m[2] * m[13] + m[12] * m[1] * m[10] - m[12] * m[2] * m[9];

    inv[2] = m[1] * m[6] * m[15] - m[1] * m[7] * m[14] - m[5] * m[2] * m[15] + m[5] * m[3] * m[14] + m[13] * m[2] * m[7] - m[13] * m[3] * m[6];
    inv[6] = -m[0] * m[6] * m[15] + m[0] * m[7] * m[14] + m[4] * m[2] * m[15] - m[4] * m[3] * m[14] - m[12] * m[2] * m[7] + m[12] * m[3] * m[6];
    inv[10] = m[0] * m[5] * m[15] - m[0] * m[7] * m[13] - m[4] * m[1] * m[15] + m[4] * m[3] * m[13] + m[12] * m[1] * m[7] - m[12] * m[3] * m[5];
    inv[14] = -m[0] * m[5] * m[14] + m[0] * m[6] * m[13] + m[4] * m[1] * m[14] - m[4] * m[2] * m[13] - m[12] * m[1] * m[6] + m[12] * m[2] * m[5];

    inv[3] = -m[1] * m[6] * m[11] + m[1] * m[7] * m[10] + m[5] * m[2] * m[11] - m[5] * m[3] * m[10] - m[9] * m[2] * m[7] + m[9] * m[3] * m[6];
    inv[7] = m[0] * m[6] * m[11] - m[0] * m[7] * m[10] - m[4] * m[2] * m[11] + m[4] * m[3] * m[10] + m[8] * m[2] * m[7] - m[8] * m[3] * m[6];
    inv[11] = -m[0] * m[5] * m[11] + m[0] * m[7] * m[9] + m[4] * m[1] * m[11] - m[4] * m[3] * m[9] - m[8] * m[1] * m[7] + m[8] * m[3] * m[5];
    inv[15] = m[0] * m[5] * m[10] - m[0] * m[6] * m[9] - m[4] * m[1] * m[10] + m[4] * m[2] * m[9] + m[8] * m[1] * m[6] - m[8] * m[2] * m[5];

    const det = m[0] * inv[0] + m[1] * inv[4] + m[2] * inv[8] + m[3] * inv[12];
    if (@abs(det) <= 1e-8 or !std.math.isFinite(det)) return null;
    const inv_det = 1.0 / det;
    for (&inv) |*v| v.* *= inv_det;
    return inv;
}

fn quatFromMat4(m: [16]f32) [4]f32 {
    const sx = @sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2]);
    const sy = @sqrt(m[4] * m[4] + m[5] * m[5] + m[6] * m[6]);
    const sz = @sqrt(m[8] * m[8] + m[9] * m[9] + m[10] * m[10]);
    if (sx <= 1e-6 or sy <= 1e-6 or sz <= 1e-6) return .{ 0, 0, 0, 1 };

    const m00 = m[0] / sx;
    const m10 = m[1] / sx;
    const m20 = m[2] / sx;
    const m01 = m[4] / sy;
    const m11 = m[5] / sy;
    const m21 = m[6] / sy;
    const m02 = m[8] / sz;
    const m12 = m[9] / sz;
    const m22 = m[10] / sz;

    const trace = m00 + m11 + m22;
    var q: [4]f32 = undefined;
    if (trace > 0.0) {
        const s = @sqrt(trace + 1.0) * 2.0;
        q = .{ (m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s, 0.25 * s };
    } else if (m00 > m11 and m00 > m22) {
        const s = @sqrt(1.0 + m00 - m11 - m22) * 2.0;
        q = .{ 0.25 * s, (m01 + m10) / s, (m02 + m20) / s, (m21 - m12) / s };
    } else if (m11 > m22) {
        const s = @sqrt(1.0 + m11 - m00 - m22) * 2.0;
        q = .{ (m01 + m10) / s, 0.25 * s, (m12 + m21) / s, (m02 - m20) / s };
    } else {
        const s = @sqrt(1.0 + m22 - m00 - m11) * 2.0;
        q = .{ (m02 + m20) / s, (m12 + m21) / s, 0.25 * s, (m10 - m01) / s };
    }
    const len = @sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
    if (len > 1e-6 and std.math.isFinite(len)) {
        return .{ q[0] / len, q[1] / len, q[2] / len, q[3] / len };
    }
    return .{ 0, 0, 0, 1 };
}

fn quatConjugate(q: [4]f32) [4]f32 {
    return .{ -q[0], -q[1], -q[2], q[3] };
}

fn quatMul(a: [4]f32, b: [4]f32) [4]f32 {
    return .{
        a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
        a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
        a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
        a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2],
    };
}

fn nlerpQuat(a: [4]f32, b: [4]f32, alpha: f32) [4]f32 {
    const dot = a[0] * b[0] + a[1] * b[1] + a[2] * b[2] + a[3] * b[3];
    const sign: f32 = if (dot < 0.0) -1.0 else 1.0;
    const inv_a = 1.0 - alpha;
    const q = [4]f32{
        a[0] * inv_a + b[0] * sign * alpha,
        a[1] * inv_a + b[1] * sign * alpha,
        a[2] * inv_a + b[2] * sign * alpha,
        a[3] * inv_a + b[3] * sign * alpha,
    };
    const len = @sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2] + q[3] * q[3]);
    if (len > 1e-6 and std.math.isFinite(len)) {
        return .{ q[0] / len, q[1] / len, q[2] / len, q[3] / len };
    }
    return .{ 0, 0, 0, 1 };
}

fn parentMatrix(world: *const engine.World, entity: engine.EntityHandle) ?[16]f32 {
    const p = world.getConst(entity, scene.Parent) orelse return null;
    if (!world.isAlive(p.entity)) return null;
    if (world.getConst(p.entity, GlobalTransform3D)) |gt| {
        return gt.m;
    }
    if (world.getConst(p.entity, LocalTransform3D)) |lt| {
        return scene.incremental.trs4(lt.*);
    }
    return null;
}

fn localToWorldPos(world: *const engine.World, entity: engine.EntityHandle, local_pos: [3]f32) [3]f32 {
    const pm = parentMatrix(world, entity) orelse return local_pos;
    return transformPoint4(pm, local_pos);
}

fn worldToLocalPose(
    world: *const engine.World,
    entity: engine.EntityHandle,
    world_pos: [3]f32,
    world_rot: [4]f32,
) struct { pos: [3]f32, rot: [4]f32 } {
    const pm = parentMatrix(world, entity) orelse return .{ .pos = world_pos, .rot = world_rot };
    const inv_pm = invertMat4(pm) orelse return .{ .pos = world_pos, .rot = world_rot };
    const local_pos = transformPoint4(inv_pm, world_pos);
    const parent_rot = quatFromMat4(pm);
    const local_rot = quatMul(quatConjugate(parent_rot), world_rot);
    return .{ .pos = local_pos, .rot = local_rot };
}

fn quatToYawRad(q: [4]f32) f32 {
    const x = q[0];
    const y = q[1];
    const z = q[2];
    const w = q[3];
    const len_sq = x * x + y * y + z * z + w * w;
    if (!std.math.isFinite(len_sq) or len_sq <= 1e-8) return 0.0;
    const inv_len = 1.0 / @sqrt(len_sq);
    const nx = x * inv_len;
    const ny = y * inv_len;
    const nz = z * inv_len;
    const nw = w * inv_len;
    const siny_cosp = 2.0 * (nw * ny + nx * nz);
    const cosy_cosp = 1.0 - 2.0 * (ny * ny + nz * nz);
    const yaw = std.math.atan2(siny_cosp, cosy_cosp);
    return if (std.math.isFinite(yaw)) yaw else 0.0;
}

fn findAnimatorInSubtree(world: *engine.World, root: engine.EntityHandle) ?*animation.Animator {
    if (world.get(root, animation.Animator)) |anim| return anim;
    var stack: [64]engine.EntityHandle = undefined;
    var sp: usize = 0;
    var it = scene.graph.children(world, root);
    while (it.next()) |child| {
        if (sp < stack.len) {
            stack[sp] = child;
            sp += 1;
        }
    }
    var visited: usize = 0;
    while (sp > 0 and visited < 64) {
        sp -= 1;
        visited += 1;
        const cur = stack[sp];
        if (world.get(cur, animation.Animator)) |anim| return anim;
        var cit = scene.graph.children(world, cur);
        while (cit.next()) |grandchild| {
            if (sp < stack.len) {
                stack[sp] = grandchild;
                sp += 1;
            }
        }
    }
    return null;
}

/// Transfers per-frame root motion from `animation.Animator` (on the character entity or its
/// visual descendant) into `MovementIntent.accumulateRootMotion`, resetting `anim.root_motion`
/// so root motion accumulates cleanly across mismatched frame and fixed-update rates.
pub fn syncAnimatorRootMotionSystem(ctx: *engine.SystemContext) !void {
    var q = try ctx.query(.{ .read = .{CharacterController}, .write = .{MovementIntent} });
    defer q.deinit();

    while (q.next()) |row| {
        const cc = row.read(CharacterController);
        if (!cc.active) continue;
        const anim = (if (cc.animator_entity) |ae|
            ctx.world.get(ae, animation.Animator)
        else
            null) orelse findAnimatorInSubtree(ctx.world, row.entity) orelse continue;
        if (!anim.enabled) continue;

        const rm = anim.root_motion;
        const yaw = quatToYawRad(rm.rotation);
        const intent = row.write(MovementIntent);
        intent.accumulateRootMotion(rm.translation, yaw);
        anim.root_motion = animation.RootMotionDelta.zero;
    }
}

/// Ensures every active `CharacterController` has a live backend handle and reaps handles
/// for despawned, removed, or deactivated entities, as well as profile-changed rebuilds.
pub fn reconcileControllersSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(CharacterService) orelse return;
    svc.clearEvents();
    if (!svc.hasBackend()) return;

    var removed = ctx.removedSince(CharacterController);
    while (removed.next()) |entity| {
        if (!ctx.world.isAlive(entity) or !ctx.world.has(entity, CharacterController)) {
            svc.destroyController(entity);
        }
    }

    var q = try ctx.query(.{ .write = .{CharacterController} });
    defer q.deinit();

    while (q.next()) |row| {
        const cc = row.write(CharacterController);
        if (!cc.active) {
            if (cc.runtime_handle != null or svc.hasController(row.entity)) {
                svc.destroyController(row.entity);
                cc.runtime_handle = null;
            }
            continue;
        }

        if (svc.hasController(row.entity)) {
            if (svc.needsProfileRebuild(row.entity, cc.profile)) {
                const stance: CharacterStance = if (ctx.world.getConst(row.entity, CharacterMovementState)) |s|
                    s.stance
                else
                    .standing;
                if (svc.rebuildController(row.entity, cc.profile, stance)) |new_handle| {
                    cc.runtime_handle = new_handle;
                } else |_| {
                    // Keep the previous functional controller intact if rebuilding fails,
                    // and emit a one-shot failure event.
                    const ev = CharacterEvent{
                        .entity = row.entity,
                        .kind = .profile_rebuild_failed,
                        .stance = stance,
                    };
                    try svc.pushEvent(ev);
                    ctx.events.post(.{
                        .name = "character.profile_rebuild_failed",
                        .payload = std.mem.asBytes(&ev),
                        .entity_handle = row.entity.toU64(),
                    }) catch {};
                }
                continue;
            }
            svc.syncProfileState(row.entity, cc.profile);
        }

        if (cc.runtime_handle == null or !svc.hasController(row.entity)) {
            const local_pos: [3]f32 = if (ctx.world.getConst(row.entity, LocalTransform3D)) |t|
                t.translation
            else
                .{ 0, 0, 0 };
            const initial_pos = localToWorldPos(ctx.world, row.entity, local_pos);

            const handle = try svc.createController(.{
                .entity = row.entity,
                .profile = cc.profile,
                .position = initial_pos,
            });
            cc.runtime_handle = handle;
            const facing = if (ctx.world.getConst(row.entity, CharacterMovementState)) |s|
                s.facing
            else
                .{ 0, 0, -1 };
            try svc.recordPose(row.entity, initial_pos, movement.facingToQuat(facing), true);
        }
    }
}

/// Runs fixed-timestep character simulation: teleports, intent consumption, stance changes,
/// movement integration, backend stepping, state publication, and edge-event emission.
pub fn simulateCharactersSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(CharacterService) orelse return;
    const backend_ctx = svc.backend_ctx orelse return;
    const vt = svc.backend_vtable orelse return;

    const dt = ctx.fixedDeltaSeconds();
    var q = try ctx.query(.{ .read = .{CharacterController} });
    defer q.deinit();

    while (q.next()) |row| {
        const cc = row.read(CharacterController);
        if (!cc.active) continue;
        const handle = svc.getHandle(row.entity) orelse continue;
        const active_profile = svc.getAppliedProfile(row.entity) orelse cc.profile;

        const prev_state: CharacterMovementState = if (ctx.world.getConst(row.entity, CharacterMovementState)) |s|
            s.*
        else
            .{
                .ground_state = vt.getGroundState(backend_ctx, handle),
                .grounded = vt.getGroundState(backend_ctx, handle) == .on_ground,
                .ground_normal = vt.getGroundNormal(backend_ctx, handle),
                .ground_velocity = vt.getGroundVelocity(backend_ctx, handle),
            };

        // 1. Handle one-shot teleport requests before integrating movement.
        var teleported = false;
        if (ctx.world.getConst(row.entity, CharacterTeleportRequest)) |tp| {
            const target_pos = movement.sanitizeVec3(tp.position);
            vt.setPosition(backend_ctx, handle, target_pos);
            if (tp.reset_velocity) {
                vt.setVelocity(backend_ctx, handle, .{ 0, 0, 0 });
            }
            try ctx.commands.remove(row.entity, CharacterTeleportRequest);
            teleported = true;
        }

        // 2. Read and consume edge-triggered fields from MovementIntent.
        var intent: MovementIntent = .{};
        if (ctx.world.get(row.entity, MovementIntent)) |intent_ptr| {
            intent = intent_ptr.*;
            intent_ptr.jump_requested = false;
            intent_ptr.root_motion_delta = .{ 0, 0, 0 };
            intent_ptr.root_motion_yaw = 0.0;
        }

        // 3. Handle stance / crouch shape transitions with backend clearance check.
        var next_stance = prev_state.stance;
        const desired_stance: CharacterStance = if (intent.crouch_requested) .crouching else .standing;
        if (desired_stance != prev_state.stance) {
            const accepted = vt.setShape(backend_ctx, handle, .{
                .radius = active_profile.capsule_radius,
                .half_height = active_profile.halfHeightForStance(desired_stance),
                .prev_half_height = active_profile.halfHeightForStance(prev_state.stance),
            });
            if (accepted) {
                next_stance = desired_stance;
            }
        }

        // 4. Read current backend kinematics and convert to ground-relative velocity.
        const pre_pos = vt.getPosition(backend_ctx, handle);
        const cur_ground_state = vt.getGroundState(backend_ctx, handle);
        const cur_ground_normal = vt.getGroundNormal(backend_ctx, handle);
        const cur_ground_vel = vt.getGroundVelocity(backend_ctx, handle);
        const cur_grounded = cur_ground_state == .on_ground;

        const backend_vel = vt.getVelocity(backend_ctx, handle);
        var rel_vel = grounding.toGroundRelativeVelocity(backend_vel, prev_state.grounded, prev_state.ground_velocity);

        // 5. Integrate horizontal + vertical velocity, slope slide, and root motion.
        const target_speed = movement.targetHorizontalSpeed(active_profile, intent, next_stance);
        rel_vel = movement.integrateHorizontalVelocity(rel_vel, intent.direction, target_speed, active_profile, cur_grounded, dt);
        rel_vel[1] = movement.integrateVerticalVelocity(rel_vel[1], cur_ground_state, intent.jump_requested, active_profile, dt);
        rel_vel = movement.applySlopeSlide(rel_vel, cur_ground_normal, cur_ground_state);
        const world_rm_delta = movement.localToWorldRootMotion(intent.root_motion_delta, prev_state.facing);
        rel_vel = movement.applyRootMotionWithMode(rel_vel, world_rm_delta, dt, active_profile.root_motion_mode);

        // 6. Re-apply platform velocity only if still grounded (not jumping off).
        const apply_platform = cur_grounded and !(intent.jump_requested and rel_vel[1] > 0.0);
        const desired_world_vel = grounding.toWorldVelocity(rel_vel, apply_platform, cur_ground_vel);

        vt.setVelocity(backend_ctx, handle, desired_world_vel);
        try vt.update(backend_ctx, handle, dt, .{ 0, -active_profile.gravity, 0 }, active_profile.step_height);

        // 7. Read post-step state from backend.
        const post_pos = vt.getPosition(backend_ctx, handle);
        const post_vel = vt.getVelocity(backend_ctx, handle);
        const post_ground_state = vt.getGroundState(backend_ctx, handle);
        const post_ground_normal = vt.getGroundNormal(backend_ctx, handle);
        const post_ground_vel = vt.getGroundVelocity(backend_ctx, handle);
        const post_grounded = post_ground_state == .on_ground;

        // Detect horizontal obstruction by comparing expected vs actual horizontal displacement.
        const expected_dx = desired_world_vel[0] * dt;
        const expected_dz = desired_world_vel[2] * dt;
        const expected_dist = @sqrt(expected_dx * expected_dx + expected_dz * expected_dz);
        const actual_dx = post_pos[0] - pre_pos[0];
        const actual_dz = post_pos[2] - pre_pos[2];
        const actual_dist = @sqrt(actual_dx * actual_dx + actual_dz * actual_dz);
        const blocked = expected_dist > 1e-3 and actual_dist < expected_dist * 0.5;

        const post_rel_vel = grounding.toGroundRelativeVelocity(post_vel, post_grounded, post_ground_vel);
        var next_facing = switch (active_profile.facing_mode) {
            .movement_direction => movement.updateFacing(prev_state.facing, intent.direction, active_profile.turn_speed_rad_s, dt),
            .target_direction => movement.updateFacing(prev_state.facing, intent.facing_target, active_profile.turn_speed_rad_s, dt),
            .manual => movement.updateFacing(.{ 0, 0, -1 }, prev_state.facing, 0.0, 0.0),
        };
        if (active_profile.root_motion_mode != .disabled and @abs(intent.root_motion_yaw) > 1e-6) {
            next_facing = movement.rotateFacingYaw(next_facing, intent.root_motion_yaw);
        }

        try svc.recordPose(row.entity, post_pos, movement.facingToQuat(next_facing), teleported);

        const next_state = CharacterMovementState{
            .velocity = post_vel,
            .grounded = post_grounded,
            .ground_state = post_ground_state,
            .ground_normal = post_ground_normal,
            .ground_velocity = post_ground_vel,
            .stance = next_stance,
            .facing = next_facing,
            .blocked = blocked,
            .speed = movement.horizontalSpeed(post_rel_vel),
            .applied_profile = active_profile,
            .profile_rebuild_failed = svc.hasProfileRebuildFailed(row.entity),
        };

        if (ctx.world.get(row.entity, CharacterMovementState)) |state_ptr| {
            state_ptr.* = next_state;
        } else {
            try ctx.commands.set(row.entity, CharacterMovementState, next_state);
        }

        // 8. Emit edge-triggered CharacterEvents.
        var event_buf: [grounding.max_events_per_tick]CharacterEvent = undefined;
        const events = grounding.detectTransitions(row.entity, prev_state, next_state, &event_buf);
        for (events) |ev| {
            try svc.pushEvent(ev);
            const ev_name: []const u8 = switch (ev.kind) {
                .landed => "character.landed",
                .left_ground => "character.left_ground",
                .blocked => "character.blocked",
                .stance_changed => "character.stance_changed",
                .profile_rebuild_failed => "character.profile_rebuild_failed",
            };
            ctx.events.post(.{
                .name = ev_name,
                .payload = std.mem.asBytes(&ev),
                .entity_handle = row.entity.toU64(),
            }) catch {};
        }
    }
}

/// Synchronizes simulated character positions and facing directions into `LocalTransform3D`.
pub fn syncTransformsSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(CharacterService) orelse return;
    const backend_ctx = svc.backend_ctx orelse return;
    const vt = svc.backend_vtable orelse return;

    var q = try ctx.query(.{ .read = .{CharacterController}, .write = .{LocalTransform3D} });
    defer q.deinit();

    while (q.next()) |row| {
        const cc = row.read(CharacterController);
        if (!cc.active) continue;
        const handle = svc.getHandle(row.entity) orelse continue;

        const world_pos = vt.getPosition(backend_ctx, handle);
        const world_rot = if (ctx.world.getConst(row.entity, CharacterMovementState)) |state|
            movement.facingToQuat(state.facing)
        else
            [4]f32{ 0, 0, 0, 1 };

        const local = worldToLocalPose(ctx.world, row.entity, world_pos, world_rot);
        const t = row.write(LocalTransform3D);
        t.translation = local.pos;
        t.rotation = local.rot;
    }
}

/// Presentation-frame hook (`SetInterpolate`) for smooth fixed-alpha visual interpolation.
/// Writes the interpolated world-space pose to `PresentationTransform3D`, leaving `LocalTransform3D`
/// as the authoritative physics pose.
pub fn interpolateCharactersSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(CharacterService) orelse return;
    if (!svc.hasBackend()) {
        var pq = try ctx.query(.{ .write = .{PresentationTransform3D} });
        defer pq.deinit();
        while (pq.next()) |prow| {
            const pt = prow.write(PresentationTransform3D);
            if (pt.owner_id == CHARACTER_PRESENTATION_OWNER_ID) pt.active = false;
        }
        return;
    }

    var removed = ctx.removedSince(CharacterController);
    while (removed.next()) |entity| {
        if (ctx.world.get(entity, PresentationTransform3D)) |pt| {
            if (pt.owner_id == CHARACTER_PRESENTATION_OWNER_ID) pt.active = false;
        }
    }

    const alpha = std.math.clamp(ctx.fixedAlpha(), 0.0, 1.0);
    var q = try ctx.query(.{ .read = .{CharacterController} });
    defer q.deinit();

    while (q.next()) |row| {
        const cc = row.read(CharacterController);
        if (!cc.active) {
            if (ctx.world.get(row.entity, PresentationTransform3D)) |pt| {
                if (pt.owner_id == CHARACTER_PRESENTATION_OWNER_ID) pt.active = false;
            }
            continue;
        }
        const hist = svc.getPoseHistory(row.entity) orelse continue;
        if (!hist.initialized) continue;

        const interp_pos = [3]f32{
            hist.prev_pos[0] + (hist.curr_pos[0] - hist.prev_pos[0]) * alpha,
            hist.prev_pos[1] + (hist.curr_pos[1] - hist.prev_pos[1]) * alpha,
            hist.prev_pos[2] + (hist.curr_pos[2] - hist.prev_pos[2]) * alpha,
        };
        const interp_rot = nlerpQuat(hist.prev_rot, hist.curr_rot, alpha);
        const scale = if (ctx.world.getConst(row.entity, LocalTransform3D)) |lxf| lxf.scale else [3]f32{ 1, 1, 1 };

        if (ctx.world.get(row.entity, PresentationTransform3D)) |pt| {
            if (pt.owner_id != 0 and pt.owner_id != CHARACTER_PRESENTATION_OWNER_ID) continue;
            pt.* = PresentationTransform3D.fromPosRotScale(interp_pos, interp_rot, scale);
            pt.owner_id = CHARACTER_PRESENTATION_OWNER_ID;
            pt.active = true;
        } else {
            var pt = PresentationTransform3D.fromPosRotScale(interp_pos, interp_rot, scale);
            pt.owner_id = CHARACTER_PRESENTATION_OWNER_ID;
            pt.active = true;
            try ctx.commands.set(row.entity, PresentationTransform3D, pt);
        }
    }
}
