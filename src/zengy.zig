//! Integrated public SDK facade (`@import("zengy")`).
//!
//! This facade re-exports the existing module instances. Core types therefore
//! retain the same identities as the legacy `@import("engine")` entrypoint.

/// Legacy headless core SDK and canonical core type definitions.
pub const engine = @import("engine");
/// Official default optional module composition.
pub const default_plugins = @import("default_plugins");
/// Startup profiles and shared module composition.
pub const bootstrap = @import("bootstrap_runtime");
/// Window capability and service types.
pub const window = @import("window");
/// Backend-neutral graphics contracts and resources.
pub const graphics = @import("graphics");
/// Asset loading and resource management.
pub const assets = @import("assets");
/// Scene data and serialization.
pub const scene = @import("scene");
/// Prefab support.
pub const prefab = @import("prefab");
/// Physics capability contracts.
pub const physics = @import("physics");
/// UI core contracts.
pub const ui_core = @import("ui_core");
/// UI markup frontend.
pub const ui_markup = @import("ui_markup");
/// UI widgets.
pub const ui_widgets = @import("ui_widgets");
/// Plume UI toolkit.
pub const ui_plume = @import("ui_plume");
/// Scripting host contracts.
pub const scripting_host = @import("scripting_host");
/// Lua scripting provider.
pub const scripting_lua = @import("scripting_lua");
/// Python scripting provider.
pub const scripting_python = @import("scripting_python");
/// Testing driver and capture APIs.
pub const testing = @import("testing");
/// File watcher adapter API.
pub const file_watcher = @import("file_watcher");
/// TOML format support.
pub const toml_format = @import("toml_format");
/// JSON format support.
pub const json_format = @import("json_format");
/// Input action and mapping APIs.
pub const input = @import("input");
/// Input haptics APIs.
pub const input_haptics = @import("input_haptics");
/// Camera components and systems.
pub const camera = @import("camera");
/// Application state management.
pub const state = @import("state");
/// Audio capability contracts.
pub const audio = @import("audio");
/// 3D scene rendering components and extraction.
pub const render_3d = @import("render_3d");
/// Editor gizmo rendering support.
pub const gizmos = @import("gizmos");
/// 3D shapes and primitives.
pub const shapes = @import("shapes");
/// Development and diagnostics tools.
pub const dev_tools = @import("dev_tools");
/// Picking and hit testing.
pub const picking = @import("picking");
/// Remote development support.
pub const remote = @import("remote");
/// Structured logging.
pub const log = @import("log");
/// Native SDL3 window provider.
pub const window_sdl3 = @import("window_sdl3");
/// Native SDL3 input provider.
pub const input_sdl3 = @import("input_sdl3");
/// zaudio backend provider.
pub const audio_zaudio = @import("audio_zaudio");
/// SDL3 audio backend provider.
pub const audio_sdl3 = @import("audio_sdl3");
/// Text rendering package.
pub const text = @import("text");
/// 2D rendering extraction.
pub const render_2d = @import("render_2d");
/// Prism rendering architecture.
pub const prism = @import("prism");
/// Helios indirect lighting support.
pub const helios = @import("helios");
/// GPU-backed 2D draw command executor.
pub const draw_2d = @import("draw_2d");
/// GPU-backed 3D mesh rendering.
pub const gpu_3d = @import("gpu_3d");
/// Native wgpu device support.
pub const wgpu_gpu = @import("wgpu_gpu");
/// wgpu graphics provider.
pub const graphics_wgpu = @import("graphics_wgpu");

/// Core application type, identical to `engine.App`.
pub const App = engine.App;
/// Core application configuration, identical to `engine.AppConfig`.
pub const AppConfig = engine.AppConfig;
/// ECS world type, identical to `engine.World`.
pub const World = engine.World;
/// Entity handle type, identical to `engine.EntityHandle`.
pub const EntityHandle = engine.EntityHandle;
/// Scheduler system context, identical to `engine.SystemContext`.
pub const SystemContext = engine.SystemContext;

test "facade aliases preserve core type identity" {
    const std = @import("std");
    try std.testing.expect(App == engine.App);
    try std.testing.expect(World == engine.World);
    try std.testing.expect(EntityHandle == engine.EntityHandle);
}
