# Zig Modular Engine (`zengy`)

**`zengy` is a headless-first, modular 2D/3D engine written in Zig.**
For a new Zig game, use the integrated `@import("zengy")` SDK and its headless or desktop
bootstrap. The lower-level `@import("engine")` core remains available for custom compositions.

---

## Why "Headless-First"?

Most game engines force every project to carry a window manager, GPU driver, UI toolkit, and scripting runtime—even when you just want to run a dedicated server, a simulation, or automated tests.

`zengy` flips that model:

1. **The Core is 100% Headless (`engine`)**  
   Out of the box, you get an Entity Component System (ECS), a deterministic frame/fixed-timestep loop, events, resources, and diagnostics—with **zero** dependencies on SDL, GPUs, UI, or scripting languages.
2. **One SDK, Selectable Profiles**
   The integrated SDK re-exports the official engine namespaces. Its headless bootstrap
   provides simulation without SDL3 or wgpu; the desktop bootstrap composes SDL3, wgpu,
   rendering and optional UI/lighting layers.
3. **Replaceable Providers**
   Engine features remain modular contracts. Backend modules can be selected in custom Zig
   compositions, while independently installed native physics plugins and external C ABI
   extensions remain optional (`include/engine_extension.h`).

---

## Quick Start

### Option A — Download Prebuilt Binaries
Check the **Releases** page on GitHub for prebuilt `Windows x64` and `Linux x64` bundles (see [Releasing & Distribution](docs/releasing.md)).

### Option B — Build from Source
Requires **Zig `0.17.1`**:

```bash
git clone https://github.com/fhorray/zengy.git
cd zengy

# Verify everything works
zig build test

# Try a headless 1,000-entity simulation (no window/GPU required)
zig build run-headless

# Provision the pinned wgpu-native SDK once for visual targets.
python tools/wgpu/install_wgpu.py --output .deps/wgpu-native

# Visual targets use the desktop SDK profile. Windows x64 SDL3 is fetched by the build;
# Linux and macOS require system SDL3.
zig build run-visual-2d -Dzengy-profile=desktop
zig build run-visual-ui -Dzengy-profile=desktop
zig build run-visual-3d -Dzengy-profile=desktop
zig build run-visual-playground -Dzengy-profile=desktop
zig build run-visual-python -Dzengy-profile=desktop
```

---

## Your First `zengy` App

A minimal headless application uses the integrated SDK and standard bootstrap:

```zig
const std = @import("std");
const zengy = @import("zengy");

pub fn main() !void {
    var app = zengy.App.init(std.heap.page_allocator, .{ .max_frames = 60 });
    defer app.deinit();
    try zengy.bootstrap.registerModules(&app, .{ .profile = .headless });
    try app.run();
}
```

For a visual app, build with `-Dzengy-profile=desktop` and call
`zengy.bootstrap.registerModules(&app, .{ .profile = .desktop })`. The bootstrap selects the
standard SDL3/wgpu renderer. Run the window event loop with
`zengy.platform.sdl3.window.runVisualLoop(&app)`; `RendererConfig` controls optional UI, Helios,
debugging and picking tools. Use `@import("engine")` only when you want to assemble the
lower-level core and modules yourself.

---

## Integrated SDK Features and Native Plugins

The namespaces below are available through `zengy.*`; do not install them one by one. The
underlying modules remain composable in Zig. `zengy add` is for independent native plugin
packages.

| Feature | SDK namespaces | Notes |
|---|---|---|
| **Window & Input** | `zengy.platform.window`, `zengy.platform.input`, `zengy.platform.sdl3` | Headless/software provider by default; SDL3 in desktop profile |
| **Rendering** | `zengy.renderer.gpu`, `zengy.renderer.wgpu`, `zengy.renderer.render_2d`, `zengy.renderer.render_3d`, `zengy.renderer.prism`, `zengy.renderer.helios` | One wgpu device, WGSL, 2D/3D and optional indirect lighting |
| **Simulation & Content** | `zengy.scene.graph`, `zengy.scene.prefab`, `zengy.assets`, `zengy.physics`, `zengy.renderer.camera` | Backend-neutral scene, assets and physics; optional physics solver plugins |
| **UI & Scripting** | `zengy.ui.core`, `zengy.ui.widgets`, `zengy.ui.plume`, `zengy.scripting.host`, `zengy.scripting.lua`, `zengy.scripting.python` | Integrated domains registered by the selected bootstrap or custom composition |
| **Independent native physics plugins** | `physics-jolt`, `physics-rapier` | Current official `zengy add` packages; these are separate from the SDK namespaces |
| **C ABI extensions** | `include/engine_extension.h` | Versioned `.dll` / `.so` / `.dylib` plugin boundary |

### Zero-Boilerplate Projects with `zengy` CLI

If you want to configure a project with an agnostic `game.toml` (without writing Zig boilerplate or forcing a specific scripting language or UI template), download a Release bundle and use the `zengy` CLI:

```bash
# Create a minimal agnostic project (game.toml)
zengy new my-game
cd my-game
zengy install
zengy run

# Install a native solver plugin only if the project needs one.
zengy list-official
zengy add physics-jolt
```

---

## Documentation & Next Steps

- **[Getting Started Guide](docs/getting-started.md)** — Setup, running demos, and composing headless vs visual apps
- **[Package Catalog](packages/README.md)** — Overview of every optional module
- **[Scripting with Python (PocketPy)](packages/scripting/python/README.md)** — Optional Python scripting guide
- **[Releasing & Distribution](docs/releasing.md)** — How CI builds and publishes releases
- **[Full Documentation Index](docs/README.md)** — API reference, architecture plan, and ADRs
