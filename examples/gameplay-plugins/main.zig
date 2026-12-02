//! Headless composition sample for reusable gameplay plugins.

const std = @import("std");
const engine = @import("engine");

/// Health and power values attached to an entity.
pub const Attributes = struct {
    health: i32 = 100,
    max_health: i32 = 100,
    power: i32 = 10,
};

/// Plugin that registers entity attributes and a damage event contract.
pub const AttributesPlugin = struct {
    /// Stable plugin identity.
    pub const id = "examples.gameplay.attributes";

    /// Registers the component type.
    pub fn build(app: *engine.App) !void {
        _ = try app.registerComponent(Attributes);
    }

    /// Applies nonnegative damage and posts a change event when health changes.
    pub fn applyDamage(app: *engine.App, entity: engine.EntityHandle, amount: i32) !void {
        if (amount <= 0) return;
        const attributes = app.world.get(entity, Attributes) orelse return error.MissingAttributes;
        const before = attributes.health;
        attributes.health = @max(0, attributes.health -| amount);
        if (attributes.health != before) {
            try app.events.post(.{
                .name = "gameplay.attributes.changed",
                .payload = "health",
            });
        }
    }
};

/// One stack of a named gameplay item.
pub const ItemStack = struct {
    item_id: u32 = 0,
    count: u16 = 0,
};

/// Fixed-capacity inventory with deterministic first-fit stack allocation.
pub const Inventory = struct {
    slots: [4]ItemStack = @splat(.{}),
};

/// Plugin that registers fixed-capacity inventory data.
pub const InventoryPlugin = struct {
    /// Stable plugin identity.
    pub const id = "examples.gameplay.inventory";

    /// Registers the inventory component type.
    pub fn build(app: *engine.App) !void {
        _ = try app.registerComponent(Inventory);
    }

    /// Adds an item to the first matching stack or the first empty slot.
    pub fn addItem(inventory: *Inventory, item_id: u32, count: u16) bool {
        if (item_id == 0 or count == 0) return false;
        for (&inventory.slots) |*slot| {
            if (slot.item_id == item_id and slot.count <= std.math.maxInt(u16) - count) {
                slot.count += count;
                return true;
            }
        }
        for (&inventory.slots) |*slot| {
            if (slot.count == 0) {
                slot.* = .{ .item_id = item_id, .count = count };
                return true;
            }
        }
        return false;
    }
};

/// Grid location and destination for a simple deterministic navigation agent.
pub const NavAgent = struct {
    x: i32 = 0,
    y: i32 = 0,
    goal_x: i32 = 0,
    goal_y: i32 = 0,
};

/// Plugin that advances agents one cell at a time along an unobstructed Manhattan path.
pub const NavigationPlugin = struct {
    /// Stable plugin identity.
    pub const id = "examples.gameplay.navigation";

    /// Registers agent data and the fixed-update movement system.
    pub fn build(app: *engine.App) !void {
        _ = try app.registerComponent(NavAgent);
        try app.addSystem(.{
            .name = "gameplay.navigation.step",
            .stage = .fixed_update,
            .run = stepAgents,
        });
    }

    /// Returns the next deterministic cell on an unobstructed Manhattan route.
    pub fn nextStep(agent: NavAgent) NavAgent {
        var next = agent;
        if (next.x != next.goal_x) {
            next.x += if (next.goal_x > next.x) 1 else -1;
        } else if (next.y != next.goal_y) {
            next.y += if (next.goal_y > next.y) 1 else -1;
        }
        return next;
    }

    fn stepAgents(ctx: *engine.SystemContext) !void {
        var query = try ctx.query(.{ .write = .{NavAgent} });
        defer query.deinit();
        while (query.next()) |row| row.write(NavAgent).* = nextStep(row.read(NavAgent).*);
    }
};

/// Reusable gameplay framework composed from ordinary static plugins.
pub const GameplayFoundation = struct {
    /// Stable plugin identity.
    pub const id = "examples.gameplay.foundation";
    /// Shared plugin dependencies.
    pub const dependencies = .{ AttributesPlugin, InventoryPlugin, NavigationPlugin };

    /// No local state is needed; dependencies supply the framework features.
    pub fn build(_: *engine.App) !void {}
};

/// Runs a short headless composition example.
pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer _ = gpa.deinit();
    var app = engine.App.init(gpa.allocator(), .{ .fixed_dt = 1.0, .max_frames = 0 });
    defer app.deinit();

    try app.addPlugin(GameplayFoundation);
    try app.initialize();
    const entity = try app.world.spawn();
    try app.world.set(entity, NavAgent, .{ .goal_x = 2, .goal_y = 1 });
    try app.tickFixed();
    try app.tickFixed();
    try app.tickFixed();
    const agent = app.world.get(entity, NavAgent).?;
    std.debug.print("Gameplay plugins composed; agent reached ({d}, {d})\n", .{ agent.x, agent.y });
}

test "attributes clamp health and publish only actual changes" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();
    try app.addPlugin(AttributesPlugin);
    observed_attribute_changes = 0;
    _ = try app.events.subscribe(0, "gameplay.attributes.changed", onAttributeChanged, null);
    try app.initialize();
    const entity = try app.world.spawn();
    try app.world.set(entity, Attributes, .{ .health = 5, .max_health = 5 });

    try AttributesPlugin.applyDamage(&app, entity, 3);
    _ = app.events.drain();
    try std.testing.expectEqual(@as(i32, 2), app.world.get(entity, Attributes).?.health);
    try std.testing.expectEqual(@as(u32, 1), observed_attribute_changes);
    try AttributesPlugin.applyDamage(&app, entity, 20);
    _ = app.events.drain();
    try std.testing.expectEqual(@as(i32, 0), app.world.get(entity, Attributes).?.health);
    try std.testing.expectEqual(@as(u32, 2), observed_attribute_changes);
    try AttributesPlugin.applyDamage(&app, entity, 5);
    _ = app.events.drain();
    try std.testing.expectEqual(@as(u32, 2), observed_attribute_changes);
}

var observed_attribute_changes: u32 = 0;

fn onAttributeChanged(_: ?*anyopaque, event: engine.EventEnvelope) void {
    if (std.mem.eql(u8, event.name, "gameplay.attributes.changed")) observed_attribute_changes += 1;
}

test "inventory stacks and fills slots in stable order" {
    var inventory = Inventory{};
    try std.testing.expect(InventoryPlugin.addItem(&inventory, 7, 2));
    try std.testing.expect(InventoryPlugin.addItem(&inventory, 7, 3));
    try std.testing.expect(InventoryPlugin.addItem(&inventory, 9, 1));
    try std.testing.expectEqual(ItemStack{ .item_id = 7, .count = 5 }, inventory.slots[0]);
    try std.testing.expectEqual(ItemStack{ .item_id = 9, .count = 1 }, inventory.slots[1]);
    try std.testing.expect(!InventoryPlugin.addItem(&inventory, 0, 1));
}

test "navigation plugin advances along an unobstructed Manhattan path" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();
    try app.addPlugin(NavigationPlugin);
    try app.initialize();
    const entity = try app.world.spawn();
    try app.world.set(entity, NavAgent, .{ .goal_x = 2, .goal_y = 1 });

    try app.tickFixed();
    try std.testing.expectEqual(NavAgent{ .x = 1, .y = 0, .goal_x = 2, .goal_y = 1 }, app.world.get(entity, NavAgent).?.*);
    try app.tickFixed();
    try app.tickFixed();
    try std.testing.expectEqual(NavAgent{ .x = 2, .y = 1, .goal_x = 2, .goal_y = 1 }, app.world.get(entity, NavAgent).?.*);
}
