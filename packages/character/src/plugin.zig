//! Engine module registration for the `official.character` package.

const engine = @import("engine");
const scene = @import("scene");
const components = @import("components.zig");
const service_mod = @import("controller_service.zig");
const systems = @import("systems.zig");

const CharacterController = components.CharacterController;
const CharacterMovementState = components.CharacterMovementState;
const CharacterTeleportRequest = components.CharacterTeleportRequest;
const MovementIntent = components.MovementIntent;
const CharacterService = service_mod.CharacterService;
const GlobalTransform3D = scene.incremental.GlobalTransform3D;
const LocalTransform3D = scene.incremental.LocalTransform3D;

/// Owner ID used when registering character services, components, and systems.
pub const MODULE_OWNER_ID: u64 = 2014;

fn accessPair(comptime comps: anytype, comptime ress: anytype) []const []const u8 {
    return comptime blk: {
        const c = engine.access.components(comps);
        const r = engine.access.resources(ress);
        var out: [c.len + r.len][]const u8 = undefined;
        for (c, 0..) |item, i| out[i] = item;
        for (r, 0..) |item, i| out[c.len + i] = item;
        const final = out;
        break :blk &final;
    };
}

fn buildModule(raw_app: *anyopaque) !void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));

    _ = try app.registerComponent(CharacterController);
    _ = try app.registerComponent(MovementIntent);
    _ = try app.registerComponent(CharacterMovementState);
    _ = try app.registerComponent(CharacterTeleportRequest);
    try app.world.enableChangeTracking(CharacterController);

    if (app.resources.get(CharacterService) == null) {
        try app.resources.insert(CharacterService, CharacterService.init(app.allocator));
    }
    errdefer _ = app.resources.remove(CharacterService);

    const svc = app.resources.get(CharacterService).?;
    try app.services.register(.{
        .capability = "engine.character.controller",
        .major_version = 1,
        .provider_id = "official.character",
        .owner_id = MODULE_OWNER_ID,
        .exclusive = true,
        .api_ptr = svc,
        .api_size = @sizeOf(CharacterService),
    });
    errdefer _ = app.services.unregisterByOwner(MODULE_OWNER_ID);

    const has_physics = (app.services.getService("engine.physics", 1) catch null) != null;

    try app.addSystem(.{
        .name = systems.SetIntent,
        .sets = &.{systems.SetIntent},
        .stage = .fixed_update,
        .before_sets = if (has_physics) &.{"physics.sync_in"} else &.{},
        .reads = engine.access.components(.{ LocalTransform3D, scene.Parent, GlobalTransform3D }),
        .writes = accessPair(.{CharacterController}, .{CharacterService}),
        .run = systems.reconcileControllersSystem,
    });
    try app.addSystem(.{
        .name = systems.SetSimulate,
        .sets = &.{systems.SetSimulate},
        .stage = .fixed_update,
        .after = &.{systems.SetIntent},
        .after_sets = if (has_physics) &.{"physics.step"} else &.{},
        .before_sets = if (has_physics) &.{"physics.sync_out"} else &.{},
        .reads = engine.access.components(.{ CharacterController, CharacterTeleportRequest }),
        .writes = accessPair(.{ MovementIntent, CharacterMovementState, CharacterTeleportRequest }, .{CharacterService}),
        .run = systems.simulateCharactersSystem,
    });
    try app.addSystem(.{
        .name = systems.SetSync,
        .sets = &.{systems.SetSync},
        .stage = .fixed_update,
        .after = &.{systems.SetSimulate},
        .after_sets = if (has_physics) &.{"physics.sync_out"} else &.{},
        .reads = engine.access.components(.{ CharacterController, CharacterMovementState, scene.Parent, GlobalTransform3D }),
        .writes = accessPair(.{LocalTransform3D}, .{CharacterService}),
        .run = systems.syncTransformsSystem,
    });
    try app.addSystem(.{
        .name = systems.SetInterpolate,
        .sets = &.{systems.SetInterpolate},
        .stage = .update,
        .after_sets = if (has_physics) &.{"physics.interpolate"} else &.{},
        .reads = accessPair(.{ CharacterController, scene.Parent, GlobalTransform3D }, .{CharacterService}),
        .writes = engine.access.components(.{LocalTransform3D}),
        .run = systems.interpolateCharactersSystem,
    });
}

fn stopModule(raw_app: *anyopaque) void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));
    _ = app.services.unregisterByOwner(MODULE_OWNER_ID);
    if (app.resources.get(CharacterService)) |svc| {
        svc.clearBackend();
    }
    _ = app.resources.remove(CharacterService);
}

/// Returns the `engine.Module` descriptor for `official.character`.
pub fn module() engine.Module {
    return .{
        .descriptor = .{
            .id = "official.character",
            .version = "0.1.0",
            .provides_capabilities = &.{"engine.character.controller/1"},
        },
        .build = buildModule,
        .rollback = stopModule,
        .stop = stopModule,
    };
}
