//! Fixed-update and presentation systems for character controllers.

const std = @import("std");
const engine = @import("engine");
const scene = @import("scene");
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
const LocalTransform3D = scene.incremental.LocalTransform3D;

/// System ordering anchor for intent ingestion (input/AI/cutscene writers run before simulation).
pub const SetIntent: []const u8 = "character.set_intent";
/// System ordering anchor for fixed-timestep character simulation.
pub const SetSimulate: []const u8 = "character.set_simulate";
/// System ordering anchor for syncing backend character poses to `LocalTransform3D`.
pub const SetSync: []const u8 = "character.set_sync";
/// System ordering anchor for render-frame interpolation / presentation updates.
pub const SetInterpolate: []const u8 = "character.set_interpolate";

/// Ensures every active `CharacterController` has a live backend handle and reaps handles
/// for despawned or deactivated entities.
pub fn reconcileControllersSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(CharacterService) orelse return;
    if (!svc.hasBackend()) return;

    svc.reapDespawned(ctx.world);

    var q = try ctx.query(.{ .write = .{CharacterController} });
    defer q.deinit();

    while (q.next()) |row| {
        const cc = row.write(CharacterController);
        if (!cc.active) {
            if (cc.runtime_handle != null) {
                svc.destroyController(row.entity);
                cc.runtime_handle = null;
            }
            continue;
        }

        if (cc.runtime_handle == null) {
            const initial_pos: [3]f32 = if (ctx.world.getConst(row.entity, LocalTransform3D)) |t|
                t.translation
            else
                .{ 0, 0, 0 };

            const handle = try svc.createController(.{
                .entity = row.entity,
                .profile = cc.profile,
                .position = initial_pos,
            });
            cc.runtime_handle = handle;
        }
    }
}

/// Runs fixed-timestep character simulation: teleports, intent consumption, stance changes,
/// movement integration, backend stepping, state publication, and edge-event emission.
pub fn simulateCharactersSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(CharacterService) orelse return;
    const backend_ctx = svc.backend_ctx orelse return;
    const vt = svc.backend_vtable orelse return;

    svc.clearEvents();

    const dt = ctx.fixedDeltaSeconds();
    var q = try ctx.query(.{ .read = .{CharacterController} });
    defer q.deinit();

    while (q.next()) |row| {
        const cc = row.read(CharacterController);
        if (!cc.active) continue;
        const handle = cc.runtime_handle orelse continue;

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
        if (ctx.world.getConst(row.entity, CharacterTeleportRequest)) |tp| {
            const target_pos = movement.sanitizeVec3(tp.position);
            vt.setPosition(backend_ctx, handle, target_pos);
            if (tp.reset_velocity) {
                vt.setVelocity(backend_ctx, handle, .{ 0, 0, 0 });
            }
            try ctx.commands.remove(row.entity, CharacterTeleportRequest);
        }

        // 2. Read and consume edge-triggered fields from MovementIntent.
        var intent: MovementIntent = .{};
        if (ctx.world.get(row.entity, MovementIntent)) |intent_ptr| {
            intent = intent_ptr.*;
            intent_ptr.jump_requested = false;
            intent_ptr.root_motion_delta = .{ 0, 0, 0 };
        }

        // 3. Handle stance / crouch shape transitions with backend clearance check.
        var next_stance = prev_state.stance;
        const desired_stance: CharacterStance = if (intent.crouch_requested) .crouching else .standing;
        if (desired_stance != prev_state.stance) {
            const accepted = vt.setShape(backend_ctx, handle, .{
                .radius = cc.profile.capsule_radius,
                .half_height = cc.profile.halfHeightForStance(desired_stance),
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
        const target_speed = movement.targetHorizontalSpeed(cc.profile, intent, next_stance);
        rel_vel = movement.integrateHorizontalVelocity(rel_vel, intent.direction, target_speed, cc.profile, cur_grounded, dt);
        rel_vel[1] = movement.integrateVerticalVelocity(rel_vel[1], cur_ground_state, intent.jump_requested, cc.profile, dt);
        rel_vel = movement.applySlopeSlide(rel_vel, cur_ground_normal, cur_ground_state);
        rel_vel = movement.applyRootMotion(rel_vel, intent.root_motion_delta, dt);

        // 6. Re-apply platform velocity only if still grounded (not jumping off).
        const apply_platform = cur_grounded and !(intent.jump_requested and rel_vel[1] > 0.0);
        const desired_world_vel = grounding.toWorldVelocity(rel_vel, apply_platform, cur_ground_vel);

        vt.setVelocity(backend_ctx, handle, desired_world_vel);
        vt.update(backend_ctx, handle, dt, .{ 0, -cc.profile.gravity, 0 }, cc.profile.step_height);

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
        const next_facing = movement.updateFacing(prev_state.facing, intent.direction);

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
        const handle = cc.runtime_handle orelse continue;

        const t = row.write(LocalTransform3D);
        t.translation = vt.getPosition(backend_ctx, handle);
        if (ctx.world.getConst(row.entity, CharacterMovementState)) |state| {
            t.rotation = movement.facingToQuat(state.facing);
        }
    }
}

/// Presentation-frame hook (`SetInterpolate`) for smooth visual interpolation.
pub fn interpolateCharactersSystem(_: *engine.SystemContext) !void {
    // Reserved for fixed-alpha visual interpolation between previous and current poses.
}
