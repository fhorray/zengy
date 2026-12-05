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
const LocalTransform3D = scene.incremental.LocalTransform3D;

fn buildModule(raw_app: *anyopaque) !void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));

    _ = try app.registerComponent(CharacterController);
    _ = try app.registerComponent(MovementIntent);
    _ = try app.registerComponent(CharacterMovementState);
    _ = try app.registerComponent(CharacterTeleportRequest);

    if (app.resources.get(CharacterService) == null) {
        try app.resources.insert(CharacterService, CharacterService.init(app.allocator));
    }

    try app.addSystem(.{
        .name = systems.SetIntent,
        .stage = .fixed_update,
        .run = systems.reconcileControllersSystem,
    });
    try app.addSystem(.{
        .name = systems.SetSimulate,
        .stage = .fixed_update,
        .after = &.{systems.SetIntent},
        .run = systems.simulateCharactersSystem,
    });
    try app.addSystem(.{
        .name = systems.SetSync,
        .stage = .fixed_update,
        .after = &.{systems.SetSimulate},
        .reads = engine.access.components(.{ CharacterController, CharacterMovementState }),
        .writes = engine.access.components(.{LocalTransform3D}),
        .run = systems.syncTransformsSystem,
    });
    try app.addSystem(.{
        .name = systems.SetInterpolate,
        .stage = .update,
        .run = systems.interpolateCharactersSystem,
    });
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
    };
}
