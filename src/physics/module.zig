//! `official.physics` module registration and lifecycle wiring.

const engine = @import("engine");
const scene = @import("scene");
const LocalTransform3D = scene.incremental.LocalTransform3D;
const components = @import("components.zig");
const config_mod = @import("config.zig");
const cabi = @import("backend/cabi.zig");
const physics_world = @import("world/physics_world.zig");
const sync = @import("systems/sync.zig");

/// Owner ID used when registering physics services, components, and systems.
pub const MODULE_OWNER_ID: u64 = 2012;

fn buildModule(raw_app: *anyopaque) !void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));

    _ = try app.registerComponent(LocalTransform3D);
    _ = try app.registerComponent(components.RigidBody);
    _ = try app.registerComponent(components.Collider);
    _ = try app.registerComponent(components.Velocity);
    _ = try app.registerComponent(components.ExternalForce);
    _ = try app.registerComponent(components.ExternalImpulse);
    _ = try app.registerComponent(components.GravityScale);
    _ = try app.registerComponent(components.MassProperties);
    _ = try app.registerComponent(components.PhysicsMaterial);
    _ = try app.registerComponent(components.CollisionLayers);
    _ = try app.registerComponent(components.Sensor);
    _ = try app.registerComponent(components.LockedAxes);
    _ = try app.registerComponent(components.Sleeping);
    _ = try app.registerComponent(components.Ccd);
    _ = try app.registerComponent(components.PhysicsInterpolation);
    _ = try app.registerComponent(components.CollisionEventsEnabled);
    _ = try app.registerComponent(components.PhysicsBodyHandle);
    _ = try app.registerComponent(components.PhysicsColliderHandle);
    try app.world.enableChangeTracking(components.PhysicsBodyHandle);

    const cfg: config_mod.PhysicsConfig = if (app.resources.get(config_mod.PhysicsConfig)) |c|
        c.*
    else blk: {
        try app.resources.insert(config_mod.PhysicsConfig, .{});
        break :blk .{};
    };

    try app.resources.insert(physics_world.PhysicsService, physics_world.PhysicsService.initWithConfig(app.allocator, cfg));
    errdefer _ = app.resources.remove(physics_world.PhysicsService);
    const svc = app.resources.get(physics_world.PhysicsService).?;

    try app.services.register(.{
        .capability = "engine.physics",
        .major_version = 1,
        .provider_id = "official.physics.noop",
        .owner_id = MODULE_OWNER_ID,
        .exclusive = true,
        .api_ptr = svc,
        .api_size = @sizeOf(physics_world.PhysicsService),
    });
    errdefer _ = app.services.unregisterByOwner(MODULE_OWNER_ID);

    try app.services.register(.{
        .capability = cabi.CAPABILITY,
        .major_version = 2,
        .provider_id = "official.physics.noop",
        .owner_id = MODULE_OWNER_ID,
        .exclusive = true,
        .api_ptr = &svc.slot,
        .api_size = @sizeOf(cabi.Slot),
    });

    try app.addSystem(.{
        .name = "physics.prepare",
        .sets = &.{sync.SetPrepare.name},
        .before_sets = &.{sync.SetSyncIn.name},
        .stage = .fixed_update,
        .run = sync.physicsPrepareSystem,
    });
    try app.addSystem(.{
        .name = "physics.sync_in",
        .sets = &.{sync.SetSyncIn.name},
        .before_sets = &.{sync.SetBeforeStep.name},
        .stage = .fixed_update,
        .run = sync.physicsSyncInSystem,
    });
    try app.addSystem(.{
        .name = "physics.before_step",
        .sets = &.{sync.SetBeforeStep.name},
        .before_sets = &.{sync.SetStep.name},
        .stage = .fixed_update,
        .run = sync.physicsHookAnchorSystem,
    });
    try app.addSystem(.{
        .name = "physics.step",
        .sets = &.{sync.SetStep.name},
        .before_sets = &.{sync.SetSyncOut.name},
        .stage = .fixed_update,
        .run = sync.physicsStepSystem,
    });
    try app.addSystem(.{
        .name = "physics.sync_out",
        .sets = &.{sync.SetSyncOut.name},
        .before_sets = &.{sync.SetEvents.name},
        .stage = .fixed_update,
        .run = sync.physicsSyncOutSystem,
    });
    try app.addSystem(.{
        .name = "physics.events",
        .sets = &.{sync.SetEvents.name},
        .before_sets = &.{sync.SetAfterStep.name},
        .stage = .fixed_update,
        .run = sync.physicsEventsSystem,
    });
    try app.addSystem(.{
        .name = "physics.after_step",
        .sets = &.{sync.SetAfterStep.name},
        .stage = .fixed_update,
        .run = sync.physicsHookAnchorSystem,
    });
    try app.addSystem(.{
        .name = "physics.interpolate",
        .sets = &.{sync.SetInterpolate.name},
        .stage = .update,
        .run = sync.physicsInterpolateSystem,
    });
}

fn stopModule(raw_app: *anyopaque) void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));
    _ = app.services.unregisterByOwner(MODULE_OWNER_ID);
    _ = app.resources.remove(physics_world.PhysicsService);
}

/// Returns the `official.physics` engine module descriptor.
pub fn module() engine.Module {
    return .{
        .descriptor = .{
            .id = "official.physics",
            .version = "0.3.0",
            .provides_capabilities = &.{ "engine.physics/1", "engine.physics.backend/2" },
        },
        .build = buildModule,
        .rollback = stopModule,
        .stop = stopModule,
    };
}
