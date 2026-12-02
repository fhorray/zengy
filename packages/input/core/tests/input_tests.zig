const std = @import("std");
const engine = @import("engine");
const window = @import("window");
const input = @import("input");

test "ButtonInput tracks pressed, justPressed, and justReleased transitions" {
    var keys: input.ButtonInput(input.KeyCode) = .{};
    try std.testing.expect(!keys.pressed(.key_w));

    keys.press(.key_w);
    try std.testing.expect(keys.pressed(.key_w));
    try std.testing.expect(keys.justPressed(.key_w));
    try std.testing.expect(!keys.justReleased(.key_w));

    keys.beginFrame();
    try std.testing.expect(keys.pressed(.key_w));
    try std.testing.expect(!keys.justPressed(.key_w));

    keys.release(.key_w);
    try std.testing.expect(!keys.pressed(.key_w));
    try std.testing.expect(keys.justReleased(.key_w));
}

test "GamepadState D-Pad and deadzone axis filtering" {
    var gp: input.GamepadState = .{ .connected = true, .deadzone = 0.15 };
    gp.setName("DualSense Wireless Controller");
    try std.testing.expectEqualStrings("DualSense Wireless Controller", gp.name());

    gp.buttons.press(.dpad_right);
    gp.buttons.press(.dpad_up);
    const dp = gp.dpad();
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), dp[0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), dp[1], 1e-4);

    gp.axes[@backingInt(input.GamepadAxis.left_stick_x)] = 0.10; // below deadzone
    gp.axes[@backingInt(input.GamepadAxis.left_stick_y)] = -0.80;
    const ls = gp.leftStick();
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), ls[0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, -0.80), ls[1], 1e-4);

    gp.touchpad_fingers[0] = .{ .down = true, .x = 0.42, .y = 0.75, .pressure = 1.0 };
    gp.touchpad_finger_count = 1;
    const f0 = gp.touchpadFinger(0).?;
    try std.testing.expectApproxEqAbs(@as(f32, 0.42), f0.x, 1e-4);
    try std.testing.expect(gp.touchpadFinger(1) == null);
}

test "GamepadState disconnect clears held controls and reports release edges" {
    var gp: input.GamepadState = .{ .connected = true, .instance_id = 42 };
    gp.buttons.press(.south);
    gp.axes[@backingInt(input.GamepadAxis.left_stick_x)] = 0.75;
    gp.touchpad_fingers[0] = .{ .down = true, .x = 0.5, .y = 0.25, .pressure = 0.8 };
    gp.touchpad_finger_count = 1;

    gp.buttons.beginFrame();
    gp.disconnect();

    try std.testing.expect(!gp.connected);
    try std.testing.expectEqual(@as(u32, 0), gp.instance_id);
    try std.testing.expect(!gp.buttons.pressed(.south));
    try std.testing.expect(gp.buttons.justReleased(.south));
    try std.testing.expectEqual(@as(f32, 0.0), gp.axes[@backingInt(input.GamepadAxis.left_stick_x)]);
    try std.testing.expectEqual(@as(u8, 0), gp.touchpad_finger_count);
    try std.testing.expect(gp.name().len == 0);
}

test "canonical InputService preserves quick key and mouse taps and pointer values" {
    var app = engine.App.init(std.testing.allocator, .{});
    defer app.deinit();

    try app.registerModule(window.module());
    try app.registerModule(input.module());

    try app.initialize();

    const win_entry = try app.services.getService("engine.input", 1);
    const win_input: *window.InputService = @ptrCast(@alignCast(@constCast(win_entry.api_ptr)));
    win_input.beginFrame();
    win_input.injectKey(@backingInt(input.KeyCode.key_w), true);
    win_input.injectKey(@backingInt(input.KeyCode.key_w), false);
    win_input.injectMouseButton(.right, true);
    win_input.injectMouseButton(.right, false);
    win_input.injectMouseMove(120.0, 80.0);
    win_input.injectMouseWheel(0.0, 2.0);

    try app.tick(1.0 / 60.0);

    const keys = app.resources.get(input.KeyInput).?;
    const mouse = app.resources.get(input.MouseInput).?;
    const motion = app.resources.get(input.AccumulatedMouseMotion).?;
    const scroll = app.resources.get(input.AccumulatedMouseScroll).?;

    try std.testing.expect(!keys.pressed(.key_w));
    try std.testing.expect(keys.justPressed(.key_w));
    try std.testing.expect(keys.justReleased(.key_w));
    try std.testing.expect(!mouse.pressed(.right));
    try std.testing.expect(mouse.justPressed(.right));
    try std.testing.expect(mouse.justReleased(.right));
    try std.testing.expectEqual([2]f32{ 120.0, 80.0 }, motion.position());
    try std.testing.expectEqual([2]f32{ 120.0, 80.0 }, motion.delta());
    try std.testing.expectEqual([2]f32{ 0.0, 2.0 }, scroll.delta());

    app.shutdown();
}

test "canonical input edges persist across fixed steps and held frames" {
    const EdgeCounter = struct {
        var count: usize = 0;

        fn observe(ctx: *engine.SystemContext) !void {
            const keys = ctx.resources.get(input.KeyInput) orelse return;
            if (keys.justPressed(.key_w)) count += 1;
        }
    };
    EdgeCounter.count = 0;

    var app = engine.App.init(std.testing.allocator, .{ .fixed_dt = 0.01, .max_fixed_steps = 4 });
    defer app.deinit();
    try app.registerModule(window.module());
    try app.registerModule(input.module());
    try app.addSystem(.{
        .name = "test.observe_input_edge",
        .stage = .fixed_update,
        .run = EdgeCounter.observe,
    });
    try app.initialize();

    const win_entry = try app.services.getService("engine.input", 1);
    const win_input: *window.InputService = @ptrCast(@alignCast(@constCast(win_entry.api_ptr)));
    const keys = app.resources.get(input.KeyInput).?;

    win_input.beginFrame();
    win_input.injectKey(@backingInt(input.KeyCode.key_w), true);
    try app.tick(0.045);
    try std.testing.expect(keys.pressed(.key_w));
    try std.testing.expect(keys.justPressed(.key_w));
    try std.testing.expectEqual(@as(usize, 4), EdgeCounter.count);

    win_input.beginFrame();
    try app.tick(0.005);
    try std.testing.expect(keys.pressed(.key_w));
    try std.testing.expect(!keys.justPressed(.key_w));

    win_input.beginFrame();
    win_input.injectKey(@backingInt(input.KeyCode.key_w), false);
    try app.tick(0.005);
    try std.testing.expect(!keys.pressed(.key_w));
    try std.testing.expect(keys.justReleased(.key_w));
}
