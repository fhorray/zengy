//! Engine module lifecycle for Recast/Detour and navigation-agent systems.

const std = @import("std");
const engine = @import("engine");
const navigation = @import("zengy").navigation;
const character = @import("character");
const scene = @import("zengy").scene.graph;
const provider_mod = @import("provider.zig");
const agents = @import("agents.zig");

/// Stable owner for the provider service, resources, and fixed-update system.
pub const MODULE_OWNER_ID: u64 = 0x4e41_5649_4741_5445;
const module_id = "official.navigation.recast";
const nav_capability = "engine.navigation.mesh";
const service_provider_id = "official.navigation.recast";

const ProviderResource = struct {
    provider: *provider_mod.RecastProvider,

    pub fn deinit(self: *ProviderResource) void {
        const allocator = self.provider.allocator;
        self.provider.deinit();
        allocator.destroy(self.provider);
    }
};

fn buildModule(raw_app: *anyopaque) !void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));
    if (app.resources.contains(ProviderResource) or app.resources.contains(navigation.NavigationServiceResource)) return error.NavigationProviderAlreadyInstalled;

    const provider = try app.allocator.create(provider_mod.RecastProvider);
    provider.* = provider_mod.RecastProvider.init(app.allocator);
    var provider_in_resource = false;
    errdefer {
        if (!provider_in_resource) {
            provider.deinit();
            app.allocator.destroy(provider);
        }
    }
    const service = provider.navigationService();

    try app.resources.insert(ProviderResource, .{ .provider = provider });
    provider_in_resource = true;
    errdefer _ = app.resources.remove(ProviderResource);
    try app.resources.insert(navigation.NavigationServiceResource, .{ .service = service });
    errdefer _ = app.resources.remove(navigation.NavigationServiceResource);
    try app.resources.insert(agents.AgentRuntime, .{ .service = service });
    errdefer _ = app.resources.remove(agents.AgentRuntime);

    const service_resource = app.resources.get(navigation.NavigationServiceResource).?;
    try app.services.register(.{
        .capability = nav_capability,
        .major_version = 1,
        .provider_id = service_provider_id,
        .owner_id = MODULE_OWNER_ID,
        .exclusive = true,
        .api_ptr = service_resource,
        .api_size = @sizeOf(navigation.NavigationServiceResource),
    });
    errdefer _ = app.services.unregisterByOwner(MODULE_OWNER_ID);

    _ = try app.registerComponent(agents.NavigationAgent);
    _ = try app.registerComponent(scene.incremental.GlobalTransform3D);
    try app.addSystem(.{
        .name = agents.set_navigation_intent,
        .sets = &.{agents.set_navigation_intent},
        .stage = .fixed_update,
        .before_sets = &.{character.SetSimulate},
        .owner_id = MODULE_OWNER_ID,
        .reads = accessPair(.{ scene.incremental.GlobalTransform3D, character.CharacterController }, .{agents.AgentRuntime}),
        .writes = engine.access.components(.{ agents.NavigationAgent, character.MovementIntent }),
        .exclusive = true,
        .thread_affinity = .main,
        .run = agents.updateAgentsSystem,
    });
}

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

fn stopModule(raw_app: *anyopaque) void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));
    _ = app.scheduler.removeSystemsByOwner(MODULE_OWNER_ID);
    _ = app.services.unregisterByOwner(MODULE_OWNER_ID);
    _ = app.resources.remove(agents.AgentRuntime);
    _ = app.resources.remove(navigation.NavigationServiceResource);
    _ = app.resources.remove(ProviderResource);
}

/// Returns the engine module that provides navigation and requires character movement.
pub fn module() engine.Module {
    return .{
        .descriptor = .{
            .id = module_id,
            .version = "0.1.0",
            .provides_capabilities = &.{ "engine.navigation.mesh/1", "engine.navigation.agents/1" },
            .required_capabilities = &.{"engine.character.controller/1"},
        },
        .build = buildModule,
        .rollback = stopModule,
        .stop = stopModule,
    };
}

test "module advertises provider and character dependency" {
    const descriptor = module().descriptor;
    try std.testing.expectEqualStrings(module_id, descriptor.id);
    try std.testing.expectEqualStrings("engine.character.controller/1", descriptor.required_capabilities[0]);
    try std.testing.expectEqual(@as(usize, 2), descriptor.provides_capabilities.len);
}
