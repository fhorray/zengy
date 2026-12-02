# Integrated SDK

The public `zengy` module is a facade over the existing SDK modules. It re-exports their namespaces and keeps `engine.App`, `engine.World`, and other core types as the canonical definitions. Existing `@import("engine")` projects remain supported. The headless profile omits native SDL3/wgpu provider namespaces so its SDK build stays independent of those system SDKs; the desktop profile exposes them.

## Profiles

Build with `-Dzengy-profile=headless` (the default) or `-Dzengy-profile=desktop`. A headless build rejects a desktop startup request with `error.DesktopProfileNotEnabled` before registering modules. A desktop build can run either profile.

```zig
const zengy = @import("zengy");

var app = zengy.App.init(allocator, .{});
defer app.deinit();
try zengy.bootstrap.registerModules(&app, .{ .profile = .headless });
```

The headless profile registers the existing default module bundle and does not initialize SDL3 or wgpu. The desktop profile registers the SDL3/wgpu, 2D draw, 3D GPU, camera, and 3D render modules used by the visual 3D example. Keep individual modules available for specialized compositions and tests.

Run the visual pilot with:

```sh
zig build run-visual-3d -Dzengy-profile=desktop
```
