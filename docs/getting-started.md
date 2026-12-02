# Getting Started with `zengy`

This guide walks through the integrated `zengy` SDK, its headless and desktop bootstraps, built-in examples, and the CLI.

## 1. Prerequisites

- **Zig `0.17.1`** (pinned in [`build.zig.zon`](../build.zig.zon)).
- **Visual demos on Windows x64**: SDL 3.4.20 headers and `SDL3.lib` are vendored in `third_party/sdl3/`. Place `SDL3.dll` in `third_party/sdl3/bin/x64/SDL3.dll` (or next to the `.exe` in `zig-out/bin/`). Install the pinned wgpu-native SDK once with `python tools/wgpu/install_wgpu.py --output .deps/wgpu-native`; any Vulkan, DX12 or Metal driver works and the Vulkan SDK is not required.
- **Linux / macOS**: Headless builds and `zig build test` work out of the box. Native visual builds on Linux/macOS require installing SDL3 system libraries.

## 2. Verify Your Environment

```bash
# Run the repository test suite
zig build test --summary all

# Cross-compile all Windows visual executables from Linux/macOS
zig build -Dtarget=x86_64-windows --summary all

# Run the diagnostic CLI
zig build run-cli
zig build run-cli -Dcli-cmd=packages
zig build run-cli -Dcli-cmd=test-scenario
```

## 3. Composing an Application

New Zig applications should depend on `@import("zengy")` and use the bootstrap to select
the standard profile. The headless profile is the default and has no SDL3/wgpu runtime
dependency:

```zig
const std = @import("std");
const zengy = @import("zengy");

pub fn main() !void {
    var app = zengy.App.init(std.heap.page_allocator, .{ .max_frames = 10 });
    defer app.deinit();
    try zengy.bootstrap.registerModules(&app, .{ .profile = .headless });
    try app.run();
}
```

The `@import("engine")` core remains supported for applications that need a custom,
low-level module composition.

### Custom Low-Level Headless Composition (no SDL / GPU)

```zig
const std = @import("std");
const engine = @import("engine");

const Velocity = struct { dx: f32, dy: f32 };

fn moveSystem(ctx: *engine.SystemContext) !void {
    var q = try ctx.query(.{ .read = .{Velocity} });
    defer q.deinit();
    while (q.next()) |row| {
        const v = row.read(Velocity);
        _ = v;
    }
}

pub fn main() !void {
    var app = engine.App.init(std.heap.page_allocator, .{ .max_frames = 10 });
    defer app.deinit();

    _ = try app.registerComponent(Velocity);
    try app.scheduler.addSystem(.{ .name = "move", .stage = .update, .run = moveSystem });

    const e = try app.world.spawn();
    try app.world.set(e, Velocity, .{ .dx = 1.0, .dy = 0.0 });

    try app.run();
}
```

### Visual 2D / UI / 3D App

For the standard visual stack, use the desktop bootstrap. Build the project with
`-Dzengy-profile=desktop`; the bootstrap registers SDL3, wgpu and the shared renderer stack.
Install the pinned wgpu-native SDK as described above, and install SDL3 on Linux/macOS.

```zig
const std = @import("std");
const zengy = @import("zengy");

pub fn main() !void {
    var app = zengy.App.init(std.heap.page_allocator, .{});
    defer app.deinit();
    try zengy.bootstrap.registerModules(&app, .{ .profile = .desktop });
    try zengy.platform.sdl3.window.runVisualLoop(&app);
}
```

Insert `zengy.platform.sdl3.window.WindowConfig` into `app.resources` before calling
`runVisualLoop` when you need a custom title, window size or resizable setting.

For example, build a visual demo with `zig build run-visual-2d -Dzengy-profile=desktop`.
SDK features such as `camera`, `input`, `scene` and `physics` are namespaces in the integrated
SDK, not packages to install individually. `zengy add` is for standalone native plugins such
as `physics-jolt` and `physics-rapier`.

## 4. Next Reading

- [Package Catalog](../packages/README.md)
- [PocketPy Python Scripting](../packages/scripting/python/README.md)
- [wgpu Backend](../src/renderer/gpu/wgpu/README.md)
- [2D Renderer](../src/renderer/render_2d/README.md) & [3D Renderer](../src/renderer/render_3d/README.md)
- [Releasing & Distribution Guide](releasing.md)
