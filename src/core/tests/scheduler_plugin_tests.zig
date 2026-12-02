//! Scheduler tests for plugin-owned system mutation and invalidation.

const std = @import("std");
const engine = @import("engine");
const testing = std.testing;

fn noop(_: *engine.SystemContext) !void {}
fn replacement(_: *engine.SystemContext) !void {}

test "owner removal deletes only owned systems and invalidates compiled state" {
    var scheduler = engine.scheduler.Scheduler.init(testing.allocator);
    defer scheduler.deinit();

    try scheduler.addSystem(.{ .name = "plugin.a", .owner_id = 41, .run = noop });
    try scheduler.addSystem(.{ .name = "plugin.b", .owner_id = 41, .stage = .post_update, .run = noop });
    try scheduler.addSystem(.{ .name = "game.system", .run = noop });
    try scheduler.buildStageSchedule(.update);
    try scheduler.buildStageSchedule(.post_update);
    scheduler.batch_plans[@intFromEnum(engine.Stage.update)] = try scheduler.parallelBatches(.update);

    try testing.expectEqual(@as(usize, 2), scheduler.removeSystemsByOwner(41));
    try testing.expect(!scheduler.hasSystem("plugin.a"));
    try testing.expect(!scheduler.hasSystem("plugin.b"));
    try testing.expect(scheduler.hasSystem("game.system"));
    try testing.expect(scheduler.dirty[@intFromEnum(engine.Stage.update)]);
    try testing.expect(scheduler.batch_plans[@intFromEnum(engine.Stage.update)] == null);
    try testing.expectEqual(@as(usize, 0), scheduler.removeSystemsByOwner(0));
    try testing.expectEqual(@as(usize, 0), scheduler.removeSystemsByOwner(41));
}

test "replacement preserves ID and stage, swaps behavior, and resets system state" {
    var scheduler = engine.scheduler.Scheduler.init(testing.allocator);
    defer scheduler.deinit();

    try scheduler.addSystem(.{ .name = "plugin.tick", .owner_id = 1, .run = noop, .writes = &.{"old"} });
    scheduler.stages[@intFromEnum(engine.Stage.update)].items[0].last_run_tick = 99;
    scheduler.dirty[@intFromEnum(engine.Stage.update)] = false;

    try scheduler.replaceSystem(.{ .name = "plugin.tick", .owner_id = 2, .run = replacement, .writes = &.{"new"} });
    const stored = scheduler.stages[@intFromEnum(engine.Stage.update)].items[0];
    try testing.expectEqualStrings("plugin.tick", stored.name);
    try testing.expectEqual(@as(u64, 2), stored.owner_id);
    try testing.expect(stored.run == replacement);
    try testing.expectEqual(@as(u64, 0), stored.last_run_tick);
    try testing.expectEqualStrings("new", stored.writes[0]);
    try testing.expect(scheduler.dirty[@intFromEnum(engine.Stage.update)]);
    try testing.expectError(error.SystemStageMismatch, scheduler.replaceSystem(.{ .name = "plugin.tick", .stage = .fixed_update, .run = noop }));
    try testing.expectError(error.UnknownSystem, scheduler.replaceSystem(.{ .name = "missing", .run = noop }));
}

test "removing one system frees it and retains the others" {
    var scheduler = engine.scheduler.Scheduler.init(testing.allocator);
    defer scheduler.deinit();

    try scheduler.addSystem(.{ .name = "a", .run = noop });
    try scheduler.addSystem(.{ .name = "b", .run = noop, .after = &.{"a"} });
    try scheduler.buildStageSchedule(.update);
    try testing.expect(scheduler.removeSystem("a"));
    try testing.expect(!scheduler.removeSystem("a"));
    try testing.expect(scheduler.hasSystem("b"));
    try testing.expectError(error.UnknownSystemDependency, scheduler.buildStageSchedule(.update));
}

test "named system sets order systems through the existing stage graph" {
    const InputSet = engine.scheduler.SystemSet("input");
    var scheduler = engine.scheduler.Scheduler.init(testing.allocator);
    defer scheduler.deinit();

    try scheduler.addSystem(.{ .name = "late.one", .run = noop, .after_sets = &.{InputSet.name} });
    try scheduler.addSystem(.{ .name = "input.one", .run = noop, .sets = &.{InputSet.name} });
    try scheduler.addSystem(.{ .name = "input.two", .run = noop, .sets = &.{InputSet.name} });
    try scheduler.buildStageSchedule(.update);

    try testing.expect(scheduler.hasSystemInSet(.update, InputSet.name, "input.one"));
    try testing.expect(scheduler.hasSystemInSet(.update, InputSet.name, "input.two"));
    try testing.expect(!scheduler.hasSystemInSet(.update, InputSet.name, "late.one"));
    const order = scheduler.execution_order[@intFromEnum(engine.Stage.update)].items;
    try testing.expectEqualStrings("input.one", scheduler.stages[@intFromEnum(engine.Stage.update)].items[order[0]].name);
    try testing.expectEqualStrings("input.two", scheduler.stages[@intFromEnum(engine.Stage.update)].items[order[1]].name);
    try testing.expectEqualStrings("late.one", scheduler.stages[@intFromEnum(engine.Stage.update)].items[order[2]].name);
}

test "system set ordering rejects unknown and cross-stage sets" {
    var scheduler = engine.scheduler.Scheduler.init(testing.allocator);
    defer scheduler.deinit();

    try scheduler.addSystem(.{ .name = "late", .run = noop, .after_sets = &.{"missing"} });
    try testing.expectError(error.UnknownSystemSet, scheduler.buildStageSchedule(.update));
    try testing.expect(scheduler.removeSystem("late"));

    try scheduler.addSystem(.{ .name = "input", .stage = .pre_update, .run = noop, .sets = &.{"input"} });
    try scheduler.addSystem(.{ .name = "late", .stage = .update, .run = noop, .after_sets = &.{"input"} });
    try testing.expectError(error.InvalidCrossStageDependency, scheduler.buildStageSchedule(.update));
}
