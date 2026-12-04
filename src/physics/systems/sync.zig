//! ECS physics synchronization systems and public system set identifiers.
//!
//! Fixed-update pipeline order:
//! `physics.prepare -> physics.sync_in -> physics.before_step -> physics.step -> physics.sync_out -> physics.events -> physics.after_step`
//! Frame-update pipeline:
//! `physics.interpolate`

const std = @import("std");
const engine = @import("engine");
const scene = @import("scene");
const LocalTransform3D = scene.incremental.LocalTransform3D;
const components = @import("../components.zig");
const events = @import("../collision/events.zig");
const interface = @import("../backend/interface.zig");
const physics_world = @import("../world/physics_world.zig");

/// Public system set names that gameplay plugins can order against via `before_sets` / `after_sets`.
pub const SetPrepare = engine.scheduler.SystemSet("physics.prepare");
pub const SetSyncIn = engine.scheduler.SystemSet("physics.sync_in");
pub const SetBeforeStep = engine.scheduler.SystemSet("physics.before_step");
pub const SetStep = engine.scheduler.SystemSet("physics.step");
pub const SetSyncOut = engine.scheduler.SystemSet("physics.sync_out");
pub const SetEvents = engine.scheduler.SystemSet("physics.events");
pub const SetAfterStep = engine.scheduler.SystemSet("physics.after_step");
pub const SetInterpolate = engine.scheduler.SystemSet("physics.interpolate");

fn buildColliderDesc(world: *const engine.World, entity: engine.EntityHandle, col: components.Collider) interface.ColliderDesc {
    const mat = if (world.getConst(entity, components.PhysicsMaterial)) |m| m.* else components.PhysicsMaterial{};
    const layers = if (world.getConst(entity, components.CollisionLayers)) |l| l.* else components.CollisionLayers{};
    const is_sensor = if (world.getConst(entity, components.Sensor)) |s| s.enabled else false;
    return .{
        .shape = col.shape,
        .local_translation = col.local_translation,
        .local_rotation = col.local_rotation,
        .material = mat,
        .layers = layers,
        .is_sensor = is_sensor,
    };
}

fn buildColliderUpdate(world: *const engine.World, entity: engine.EntityHandle, col: components.Collider) interface.ColliderUpdate {
    const mat = if (world.getConst(entity, components.PhysicsMaterial)) |m| m.* else components.PhysicsMaterial{};
    const layers = if (world.getConst(entity, components.CollisionLayers)) |l| l.* else components.CollisionLayers{};
    const is_sensor = if (world.getConst(entity, components.Sensor)) |s| s.enabled else false;
    return .{
        .shape = col.shape,
        .local_translation = col.local_translation,
        .local_rotation = col.local_rotation,
        .material = mat,
        .layers = layers,
        .is_sensor = is_sensor,
    };
}

fn isUnitScale(scale: [3]f32) bool {
    return @abs(scale[0] - 1.0) <= 1e-3 and
        @abs(scale[1] - 1.0) <= 1e-3 and
        @abs(scale[2] - 1.0) <= 1e-3;
}

fn collectChangedEntities(ctx: *engine.SystemContext, comptime T: type, set: *std.AutoHashMapUnmanaged(engine.EntityHandle, void), allocator: std.mem.Allocator) !void {
    var q = try ctx.query(.{ .read = .{T}, .changed = .{T} });
    defer q.deinit();
    while (q.next()) |row| {
        try set.put(allocator, row.entity, {});
    }
}

/// Reaps backend bodies and colliders whose entity died or lost required physics components.
pub fn physicsPrepareSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(physics_world.PhysicsService) orelse return;
    if (!svc.hasBackend()) return;

    var failed_removed = ctx.removedSince(components.PhysicsBodyHandle);
    while (failed_removed.next()) |e| {
        _ = svc.failed_entities.remove(e);
    }

    var doomed: std.ArrayList(u64) = .empty;
    defer doomed.deinit(svc.allocator);

    var it = svc.live_bodies.iterator();
    while (it.next()) |entry| {
        const e = entry.value_ptr.*;
        const valid_handle = if (ctx.world.getConst(e, components.PhysicsBodyHandle)) |h|
            (h.epoch != svc.backend_epoch or h.id == entry.key_ptr.*)
        else
            true;
        const owned = ctx.world.isAlive(e) and
            ctx.world.has(e, components.RigidBody) and
            ctx.world.has(e, LocalTransform3D) and
            valid_handle;
        if (!owned) {
            try doomed.append(svc.allocator, entry.key_ptr.*);
        }
    }
    for (doomed.items) |id| svc.destroyBody(id);

    // Reap separate colliders whose `Collider` component was removed or whose parent body vanished.
    if (svc.supportsSeparateColliders()) {
        var doomed_colliders: std.ArrayList(engine.EntityHandle) = .empty;
        defer doomed_colliders.deinit(svc.allocator);
        var cit = svc.entity_to_collider.keyIterator();
        while (cit.next()) |ent_ptr| {
            const e = ent_ptr.*;
            var valid = ctx.world.isAlive(e) and ctx.world.has(e, components.Collider);
            if (valid) {
                if (ctx.world.getConst(e, components.ColliderOf)) |col_of| {
                    valid = ctx.world.isAlive(col_of.body_entity) and svc.entity_to_body.contains(col_of.body_entity);
                } else {
                    valid = svc.entity_to_body.contains(e);
                }
            }
            if (!valid) {
                try doomed_colliders.append(svc.allocator, e);
            }
        }
        for (doomed_colliders.items) |e| svc.destroyColliderForEntity(e);
    }
}

/// Creates missing backend bodies/colliders and incrementally pushes changed properties,
/// poses, velocities, forces, and impulses before `physics.step`.
pub fn physicsSyncInSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(physics_world.PhysicsService) orelse return;
    if (!svc.hasBackend()) return;

    svc.skipped_static_count = 0;
    const separate_colliders = svc.supportsSeparateColliders();

    var body_dirty: std.AutoHashMapUnmanaged(engine.EntityHandle, void) = .empty;
    defer body_dirty.deinit(svc.allocator);
    var pose_dirty: std.AutoHashMapUnmanaged(engine.EntityHandle, void) = .empty;
    defer pose_dirty.deinit(svc.allocator);
    var collider_dirty: std.AutoHashMapUnmanaged(engine.EntityHandle, void) = .empty;
    defer collider_dirty.deinit(svc.allocator);

    try collectChangedEntities(ctx, components.RigidBody, &body_dirty, svc.allocator);
    try collectChangedEntities(ctx, components.MassProperties, &body_dirty, svc.allocator);
    try collectChangedEntities(ctx, components.GravityScale, &body_dirty, svc.allocator);
    try collectChangedEntities(ctx, components.LockedAxes, &body_dirty, svc.allocator);
    try collectChangedEntities(ctx, components.Ccd, &body_dirty, svc.allocator);
    try collectChangedEntities(ctx, LocalTransform3D, &pose_dirty, svc.allocator);
    try collectChangedEntities(ctx, components.Collider, &collider_dirty, svc.allocator);
    try collectChangedEntities(ctx, components.PhysicsMaterial, &collider_dirty, svc.allocator);
    try collectChangedEntities(ctx, components.CollisionLayers, &collider_dirty, svc.allocator);
    try collectChangedEntities(ctx, components.Sensor, &collider_dirty, svc.allocator);

    var q = try ctx.query(.{ .read = .{ components.RigidBody, LocalTransform3D } });
    defer q.deinit();
    while (q.next()) |row| {
        const rb = row.read(components.RigidBody);
        const xf = row.read(LocalTransform3D);
        const e = row.entity;

        if (svc.failed_entities.get(e)) |fail_epoch| {
            if (fail_epoch == svc.backend_epoch and ctx.world.has(e, components.PhysicsBodyHandle)) continue;
            _ = svc.failed_entities.remove(e);
        }

        if (ctx.world.getConst(e, components.PhysicsBodyHandle)) |h| {
            if (h.epoch == svc.backend_epoch and h.id == components.PhysicsBodyHandle.failed_id) continue;
        }

        var body_id = svc.entity_to_body.get(e) orelse 0;
        if (body_id == 0) {
            // Reject unsupported hierarchy or non-unit scale explicitly rather than creating misaligned bodies.
            if (ctx.world.has(e, scene.Parent) or !isUnitScale(xf.scale)) {
                ctx.diagnostics.log(.warn, "physics", "RigidBody entity has Parent or non-unit scale (unsupported in Phase 1); skipped") catch {};
                try svc.failed_entities.put(svc.allocator, e, svc.backend_epoch);
                try ctx.commands.set(e, components.PhysicsBodyHandle, .{
                    .id = components.PhysicsBodyHandle.failed_id,
                    .epoch = svc.backend_epoch,
                });
                continue;
            }

            const mass_props = if (ctx.world.getConst(e, components.MassProperties)) |m| m.* else components.MassProperties{};
            const grav_scale = if (ctx.world.getConst(e, components.GravityScale)) |g| g.* else components.GravityScale{};
            const locked_axes = if (ctx.world.getConst(e, components.LockedAxes)) |l| l.* else components.LockedAxes{};
            const ccd = if (ctx.world.getConst(e, components.Ccd)) |c| c.enabled else false;
            const col_desc: ?interface.ColliderDesc = if (!separate_colliders) blk: {
                break :blk if (ctx.world.getConst(e, components.Collider)) |c| buildColliderDesc(ctx.world, e, c.*) else null;
            } else null;

            body_id = svc.createBody(.{
                .pose = .{ .pos = xf.translation, .rot = xf.rotation },
                .entity = e,
                .body = rb.*,
                .mass_properties = mass_props,
                .gravity_scale = grav_scale,
                .locked_axes = locked_axes,
                .ccd = ccd,
                .initial_collider = col_desc,
            }) catch {
                ctx.diagnostics.log(.warn, "physics", "createBody failed; entity skipped until PhysicsBodyHandle is removed") catch {};
                try svc.failed_entities.put(svc.allocator, e, svc.backend_epoch);
                try ctx.commands.set(e, components.PhysicsBodyHandle, .{
                    .id = components.PhysicsBodyHandle.failed_id,
                    .epoch = svc.backend_epoch,
                });
                continue;
            };

            try ctx.commands.set(e, components.PhysicsBodyHandle, .{
                .id = body_id,
                .epoch = svc.backend_epoch,
            });

            if (separate_colliders) {
                if (ctx.world.getConst(e, components.Collider)) |col| {
                    const cid = svc.createCollider(e, body_id, buildColliderDesc(ctx.world, e, col.*)) catch 0;
                    if (cid != 0) {
                        try ctx.commands.set(e, components.PhysicsColliderHandle, .{
                            .id = cid,
                            .epoch = svc.backend_epoch,
                        });
                    }
                }
            }

            if (ctx.world.getConst(e, components.Velocity)) |vel| {
                svc.setBodyVelocity(body_id, vel.*) catch {};
                try svc.last_solver_velocity.put(svc.allocator, e, vel.*);
            }
            if (ctx.world.get(e, components.PhysicsInterpolation)) |interp| {
                interp.previous_pos = xf.translation;
                interp.previous_rot = xf.rotation;
                interp.current_pos = xf.translation;
                interp.current_rot = xf.rotation;
                interp.interpolated_pos = xf.translation;
                interp.interpolated_rot = xf.rotation;
                interp.initialized = true;
            }
        } else {
            // Attach or update primary collider on the body entity.
            if (separate_colliders) {
                if (svc.colliderIdFor(e)) |cid| {
                    if (collider_dirty.contains(e)) {
                        if (ctx.world.getConst(e, components.Collider)) |col| {
                            svc.updateCollider(cid, buildColliderUpdate(ctx.world, e, col.*)) catch {};
                        }
                    }
                } else if (ctx.world.getConst(e, components.Collider)) |col| {
                    const cid = svc.createCollider(e, body_id, buildColliderDesc(ctx.world, e, col.*)) catch 0;
                    if (cid != 0) {
                        try ctx.commands.set(e, components.PhysicsColliderHandle, .{
                            .id = cid,
                            .epoch = svc.backend_epoch,
                        });
                    }
                }
            }

            const has_body_edit = body_dirty.contains(e);
            const has_pose_edit = pose_dirty.contains(e);

            if (rb.body_type == .static and !has_body_edit and !has_pose_edit) {
                svc.skipped_static_count += 1;
                continue;
            }

            if (has_body_edit) {
                const mass_props = if (ctx.world.getConst(e, components.MassProperties)) |m| m.* else components.MassProperties{};
                const grav_scale = if (ctx.world.getConst(e, components.GravityScale)) |g| g.* else components.GravityScale{};
                const locked_axes = if (ctx.world.getConst(e, components.LockedAxes)) |l| l.* else components.LockedAxes{};
                const ccd = if (ctx.world.getConst(e, components.Ccd)) |c| c.enabled else false;
                svc.updateBody(body_id, .{
                    .body_type = rb.body_type,
                    .linear_damping = rb.linear_damping,
                    .angular_damping = rb.angular_damping,
                    .mass_properties = mass_props,
                    .gravity_scale = grav_scale.scale,
                    .locked_axes = locked_axes,
                    .can_sleep = rb.can_sleep,
                    .ccd = ccd,
                }) catch {};
            }

            if (rb.body_type == .static) {
                if (has_pose_edit) {
                    svc.setBodyPose(body_id, .{ .pos = xf.translation, .rot = xf.rotation });
                }
                continue;
            }

            if (rb.body_type == .kinematic) {
                svc.setBodyPose(body_id, .{ .pos = xf.translation, .rot = xf.rotation });
                if (ctx.world.getConst(e, components.Velocity)) |vel| {
                    svc.setBodyVelocity(body_id, vel.*) catch {};
                }
                continue;
            }

            // Dynamic body: push gameplay Velocity edits that differ from the last solver snapshot.
            if (ctx.world.getConst(e, components.Velocity)) |vel| {
                const changed_from_solver = if (svc.last_solver_velocity.get(e)) |prev_v|
                    !std.meta.eql(vel.*, prev_v)
                else
                    true;
                if (changed_from_solver) {
                    svc.setBodyVelocity(body_id, vel.*) catch {};
                    try svc.last_solver_velocity.put(svc.allocator, e, vel.*);
                }
            }
        }

        if (rb.body_type == .static or rb.body_type == .kinematic) continue;

        if (ctx.world.getConst(e, components.ExternalForce)) |cef| {
            const zero_force = cef.force[0] == 0 and cef.force[1] == 0 and cef.force[2] == 0;
            const zero_torque = cef.torque[0] == 0 and cef.torque[1] == 0 and cef.torque[2] == 0;
            if (!zero_force or !zero_torque) {
                svc.applyForce(body_id, cef.force, cef.torque) catch {};
                if (!cef.persistent) {
                    const ef = ctx.get(e, components.ExternalForce).?;
                    ef.force = .{ 0, 0, 0 };
                    ef.torque = .{ 0, 0, 0 };
                }
            }
        }

        if (ctx.world.getConst(e, components.ExternalImpulse)) |cei| {
            const zero_imp = cei.impulse[0] == 0 and cei.impulse[1] == 0 and cei.impulse[2] == 0;
            const zero_ang = cei.angular_impulse[0] == 0 and cei.angular_impulse[1] == 0 and cei.angular_impulse[2] == 0;
            if (!zero_imp or !zero_ang) {
                svc.applyImpulse(body_id, cei.impulse, cei.angular_impulse) catch {};
                const ei = ctx.get(e, components.ExternalImpulse).?;
                ei.impulse = .{ 0, 0, 0 };
                ei.angular_impulse = .{ 0, 0, 0 };
            }
        }
    }

    // Separate child colliders attached via `ColliderOf` (multi-collider bodies).
    if (separate_colliders) {
        var cq = try ctx.query(.{ .read = .{ components.Collider, components.ColliderOf } });
        defer cq.deinit();
        while (cq.next()) |row| {
            const col = row.read(components.Collider);
            const col_of = row.read(components.ColliderOf);
            const ce = row.entity;
            const parent_body_id = svc.entity_to_body.get(col_of.body_entity) orelse continue;

            if (svc.colliderIdFor(ce)) |cid| {
                if (collider_dirty.contains(ce)) {
                    svc.updateCollider(cid, buildColliderUpdate(ctx.world, ce, col.*)) catch {};
                }
            } else {
                const cid = svc.createCollider(ce, parent_body_id, buildColliderDesc(ctx.world, ce, col.*)) catch continue;
                try ctx.commands.set(ce, components.PhysicsColliderHandle, .{
                    .id = cid,
                    .epoch = svc.backend_epoch,
                });
            }
        }
    }
}

/// Executes the active physics backend step during `.fixed_update`.
pub fn physicsStepSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(physics_world.PhysicsService) orelse return;
    try svc.step(ctx.fixedDeltaSeconds());
}

/// Pulls dynamic body poses and velocities back into `LocalTransform3D` and `Velocity`.
/// Uses `PhysicsService.entity_to_body` as authoritative source so tick-1 bodies are synced immediately.
pub fn physicsSyncOutSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(physics_world.PhysicsService) orelse return;
    if (!svc.hasBackend()) return;
    svc.skipped_unchanged_dynamic = 0;

    var it = svc.entity_to_body.iterator();
    while (it.next()) |entry| {
        const e = entry.key_ptr.*;
        const body_id = entry.value_ptr.*;
        if (!ctx.world.isAlive(e)) continue;
        const rb = ctx.world.getConst(e, components.RigidBody) orelse continue;
        if (rb.body_type != .dynamic) continue;

        if (svc.getBodyPose(body_id)) |pose| {
            if (ctx.world.get(e, components.PhysicsInterpolation)) |interp| {
                if (!interp.initialized) {
                    interp.previous_pos = pose.pos;
                    interp.previous_rot = pose.rot;
                    interp.current_pos = pose.pos;
                    interp.current_rot = pose.rot;
                    interp.interpolated_pos = pose.pos;
                    interp.interpolated_rot = pose.rot;
                    interp.initialized = true;
                } else {
                    interp.previous_pos = interp.current_pos;
                    interp.previous_rot = interp.current_rot;
                    interp.current_pos = pose.pos;
                    interp.current_rot = pose.rot;
                }
            }
            if (ctx.world.getConst(e, LocalTransform3D)) |xf_const| {
                if (!std.meta.eql(xf_const.translation, pose.pos) or !std.meta.eql(xf_const.rotation, pose.rot)) {
                    const xf = ctx.get(e, LocalTransform3D).?;
                    xf.translation = pose.pos;
                    xf.rotation = pose.rot;
                } else {
                    svc.skipped_unchanged_dynamic += 1;
                }
            }
        }

        if (ctx.world.getConst(e, components.Velocity)) |vel_const| {
            if (svc.getBodyVelocity(body_id)) |bv| {
                try svc.last_solver_velocity.put(svc.allocator, e, bv);
                if (!std.meta.eql(vel_const.*, bv)) {
                    const vel = ctx.get(e, components.Velocity).?;
                    vel.* = bv;
                }
            }
        }
    }
}

fn entityEventsEnabled(world: *const engine.World, e: engine.EntityHandle) bool {
    if (world.getConst(e, components.CollisionEventsEnabled)) |flag| {
        return flag.enabled;
    }
    return true;
}

/// Drains contact and sensor events from the backend into `svc.tick_events` (non-destructive)
/// and posts them on `EventBus`, respecting `CollisionEventsEnabled` and bounding batch iterations.
pub fn physicsEventsSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(physics_world.PhysicsService) orelse return;
    svc.tick_events.clearRetainingCapacity();
    if (!svc.hasBackend()) return;

    var buf: [256]events.CollisionEvent = undefined;
    var batch: usize = 0;
    while (batch < 16) : (batch += 1) {
        const count = @min(svc.drainEvents(&buf), buf.len);
        if (count == 0) break;
        for (buf[0..count]) |ev| {
            if (!entityEventsEnabled(ctx.world, ev.entity_a) or
                !entityEventsEnabled(ctx.world, ev.entity_b))
            {
                continue;
            }
            try svc.tick_events.append(svc.allocator, ev);

            try ctx.events.post(.{
                .name = "physics.collision",
                .payload = std.mem.asBytes(&ev),
                .entity_handle = @bitCast(ev.entity_a),
            });
            switch (ev.phase) {
                .started => if (ev.is_sensor) {
                    const se: events.SensorEntered = .{ .sensor = ev.entity_a, .other = ev.entity_b };
                    try ctx.events.post(.{
                        .name = "physics.sensor_entered",
                        .payload = std.mem.asBytes(&se),
                        .entity_handle = @bitCast(ev.entity_a),
                    });
                } else {
                    const cs: events.CollisionStarted = .{
                        .entity_a = ev.entity_a,
                        .entity_b = ev.entity_b,
                        .normal = ev.normal,
                        .impulse = ev.impulse,
                    };
                    try ctx.events.post(.{
                        .name = "physics.collision_started",
                        .payload = std.mem.asBytes(&cs),
                        .entity_handle = @bitCast(ev.entity_a),
                    });
                },
                .ended => if (ev.is_sensor) {
                    const se: events.SensorExited = .{ .sensor = ev.entity_a, .other = ev.entity_b };
                    try ctx.events.post(.{
                        .name = "physics.sensor_exited",
                        .payload = std.mem.asBytes(&se),
                        .entity_handle = @bitCast(ev.entity_a),
                    });
                } else {
                    const ce: events.CollisionEnded = .{
                        .entity_a = ev.entity_a,
                        .entity_b = ev.entity_b,
                    };
                    try ctx.events.post(.{
                        .name = "physics.collision_ended",
                        .payload = std.mem.asBytes(&ce),
                        .entity_handle = @bitCast(ev.entity_a),
                    });
                },
            }
        }
        if (count < buf.len) break;
    }
}

/// No-op anchor system establishing the public `physics.before_step` and `physics.after_step` sets.
pub fn physicsHookAnchorSystem(_: *engine.SystemContext) !void {}

/// Computes visually interpolated poses in `PhysicsInterpolation.interpolated_pos/rot` during `.update`
/// using the scheduler's accumulator fraction `ctx.fixedAlpha()`, without overwriting `LocalTransform3D`.
pub fn physicsInterpolateSystem(ctx: *engine.SystemContext) !void {
    const svc = ctx.resources.get(physics_world.PhysicsService) orelse return;
    if (!svc.hasBackend() or !svc.config.interpolation) return;

    const alpha = ctx.fixedAlpha();
    var q = try ctx.query(.{
        .read = .{ components.RigidBody, components.PhysicsBodyHandle },
        .write = .{components.PhysicsInterpolation},
    });
    defer q.deinit();
    while (q.next()) |row| {
        const rb = row.read(components.RigidBody);
        if (rb.body_type != .dynamic) continue;
        const bh = row.read(components.PhysicsBodyHandle);
        if (bh.epoch != svc.backend_epoch or bh.id == 0 or bh.id == components.PhysicsBodyHandle.failed_id) continue;

        const interp = row.write(components.PhysicsInterpolation);
        if (!interp.enabled or !interp.initialized) continue;
        const pose = interface.interpolatePose(
            .{ .pos = interp.previous_pos, .rot = interp.previous_rot },
            .{ .pos = interp.current_pos, .rot = interp.current_rot },
            alpha,
        );
        interp.interpolated_pos = pose.pos;
        interp.interpolated_rot = pose.rot;
    }
}
