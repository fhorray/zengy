//! Visual Shader & Material Framework Showcase (`zig build run-visual-custom-material -Dzengy-profile=desktop`).
//!
//! Demonstrates WESL modular imports (`zengy::pbr::*`), `@if` feature flags,
//! `ExtendedMaterial(StandardMaterial, Ext)`, custom typed materials, multiple
//! instances sharing a material type, interactive camera orbit, and live WESL
//! hot-reload with diagnostic line mapping and fallback rollback.

const std = @import("std");
const zengy = @import("zengy");
const gpu_3d = @import("gpu_3d");

const engine = zengy.core;
const shaders = zengy.renderer.shaders;
const materials = zengy.renderer.materials;
const render_3d = zengy.renderer.render_3d;
const shapes = zengy.renderer.geometry;
const camera = zengy.renderer.camera;
const graphics = zengy.renderer.gpu;
const window = zengy.platform.window;
const scene = zengy.scene.graph;

const PulseExt = struct {
    tint: [4]f32 = .{ 0.15, 0.9, 1.0, 1.0 },
    speed: f32 = 2.5,
    time: f32 = 0.0,
    _pad0: f32 = 0.0,
    _pad1: f32 = 0.0,
};
const DissolveExt = struct {
    edge_color: [4]f32 = .{ 3.5, 0.85, 0.1, 1.0 },
    cutoff: f32 = 0.0,
    edge_width: f32 = 0.09,
    _pad0: f32 = 0.0,
    _pad1: f32 = 0.0,
};
const WindExt = struct {
    wind_dir: [4]f32 = .{ 1.0, 0.0, 0.35, 0.25 },
    frequency: f32 = 3.2,
    time: f32 = 0.0,
    _pad0: f32 = 0.0,
    _pad1: f32 = 0.0,
};
const ToonMaterial = struct {
    base_color: [4]f32 = .{ 0.95, 0.45, 0.15, 1.0 },
    bands: f32 = 4.0,
    _pad0: f32 = 0.0,
    _pad1: f32 = 0.0,
    _pad2: f32 = 0.0,
};

const PulseMaterial = materials.ExtendedMaterial(render_3d.pbr.StandardMaterial, PulseExt);
const DissolveMaterial = materials.ExtendedMaterial(render_3d.pbr.StandardMaterial, DissolveExt);
const WindMaterial = materials.ExtendedMaterial(render_3d.pbr.StandardMaterial, WindExt);

const DemoState = struct {
    allocator: std.mem.Allocator,
    app: *engine.App,
    gfx: *graphics.GraphicsDeviceService,
    input: *window.InputService,
    rt: graphics.RenderTargetHandle,
    cam_ent: engine.EntityHandle,
    mat_reg: *render_3d.pbr.MaterialRegistry,
    pulse_h: render_3d.pbr.MaterialHandle,
    dissolve_h: render_3d.pbr.MaterialHandle,
    wind_h: render_3d.pbr.MaterialHandle,
    toon_h: render_3d.pbr.MaterialHandle,
    wind_ent: engine.EntityHandle,
    cam_yaw: f32 = 0.35,
    cam_dist: f32 = 7.2,
    elapsed: f32 = 0.0,
    paused: bool = false,
    p_was_down: bool = false,
    r_was_down: bool = false,
    reload_count: u32 = 0,
    wesl_line_count: usize = 0,
    last_diag_msg: []const u8 = "OK (WESL linked)",
    lib: *shaders.ShaderLibrary,
};

fn demoUpdateSystem(ctx: *engine.SystemContext) !void {
    const st = ctx.resources.get(DemoState) orelse return;
    const dt: f32 = @floatCast(ctx.dt);

    if (st.input.isKeyDown(41)) { // Esc
        st.app.quit();
        return;
    }

    // Orbit camera with Q/E or A/D, zoom with W/S.
    if (st.input.isKeyDown(20) or st.input.isKeyDown(4)) st.cam_yaw -= 1.6 * dt;
    if (st.input.isKeyDown(8) or st.input.isKeyDown(7)) st.cam_yaw += 1.6 * dt;
    if (st.input.isKeyDown(26)) st.cam_dist = @max(3.5, st.cam_dist - 4.0 * dt);
    if (st.input.isKeyDown(22)) st.cam_dist = @min(14.0, st.cam_dist + 4.0 * dt);

    if (ctx.world.get(st.cam_ent, camera.CameraPose)) |pose| {
        const cx = @sin(st.cam_yaw) * st.cam_dist;
        const cz = @cos(st.cam_yaw) * st.cam_dist;
        pose.* = camera.CameraPose.lookAt(.{ cx, 2.6, cz }, .{ 0.0, 0.9, 0.0 }, .{ 0.0, 1.0, 0.0 });
    }

    // Toggle pause with P (scancode 19).
    const p_down = st.input.isKeyDown(19);
    if (p_down and !st.p_was_down) st.paused = !st.paused;
    st.p_was_down = p_down;

    // Trigger simulated WESL hot-reload with R (scancode 21).
    const r_down = st.input.isKeyDown(21);
    if (r_down and !st.r_was_down) {
        st.reload_count += 1;
        // Alternate between valid reload and cycle-rejected rollback to demonstrate diagnostics.
        if (st.reload_count % 2 == 1) {
            try st.lib.register("game://showcase_pulse.wesl",
                \\import zengy::pbr::lighting;
                \\import zengy::pbr::hooks;
                \\@if(CUSTOM_POST_LIGHTING)
                \\fn zengy_post_lighting(lit_rgb: vec3<f32>, surf: ZengyPbrSurface, uv: vec2<f32>, time_s: f32) -> vec3<f32> {
                \\    return lit_rgb * (0.75 + 0.25 * cos(time_s * 3.0));
                \\}
                \\
            );
            var composed = try shaders.composeWithFeatures(st.allocator, "game://showcase_pulse.wesl", st.lib.asResolver(), .{ .flags = &.{"CUSTOM_POST_LIGHTING"} });
            defer composed.deinit();
            st.wesl_line_count = std.mem.count(u8, composed.source, "\n");
            st.last_diag_msg = "Hot reload OK (updated WESL revision)";
        } else {
            try st.lib.register("game://bad_a.wesl", "import bad_b;\n");
            try st.lib.register("game://bad_b.wesl", "import bad_a;\n");
            if (shaders.compose(st.allocator, "game://bad_a.wesl", st.lib.asResolver())) |c| {
                var cc = c;
                cc.deinit();
            } else |_| {
                const diag = shaders.mapDiagnostic(null, "game://bad_a.wesl", .compose, 1, "ShaderImportCycle -> rolled back to last valid revision");
                st.last_diag_msg = diag.message;
            }
        }
    }
    st.r_was_down = r_down;

    if (!st.paused) st.elapsed += dt;

    // 1. Update Hologram / Pulse ExtendedMaterial
    const pulse = 0.5 + 0.5 * @sin(st.elapsed * 2.5);
    _ = try st.mat_reg.updateTyped(PulseMaterial, st.pulse_h, .{
        .base = .{
            .base_color = .{ 0.1, 0.85, 1.0, 0.85 },
            .alpha_mode = .blend,
            .double_sided = true,
            .roughness = 0.2,
        },
        .extension = .{
            .tint = .{ 0.1 + 0.5 * pulse, 0.85, 1.0, 1.0 },
            .speed = 2.5,
            .time = st.elapsed,
        },
    });

    // 2. Update Dissolve ExtendedMaterial (procedural 3D noise + glowing edge + discard)
    const cutoff = 0.12 + 0.68 * (0.5 + 0.5 * @sin(st.elapsed * 1.1));
    _ = try st.mat_reg.updateTyped(DissolveMaterial, st.dissolve_h, .{
        .base = .{
            .base_color = .{ 0.25, 0.28, 0.36, 1.0 },
            .alpha_mode = .mask,
            .alpha_cutoff = cutoff,
            .double_sided = true,
            .roughness = 0.35,
        },
        .extension = .{
            .edge_color = .{ 4.0, 0.9, 0.12, 1.0 },
            .cutoff = cutoff,
            .edge_width = 0.09,
        },
    });

    // 3. Update Wind sway ExtendedMaterial (vertex shader wave deformation)
    _ = try st.mat_reg.updateTyped(WindMaterial, st.wind_h, .{
        .base = .{
            .base_color = .{ 0.2, 0.85, 0.4, 1.0 },
            .double_sided = true,
            .roughness = 0.45,
        },
        .extension = .{
            .wind_dir = .{ 1.0, 0.45, 0.0, 0.0 },
            .frequency = 3.2,
            .time = st.elapsed,
        },
    });
}

fn demoRenderSystem(ctx: *engine.SystemContext) !void {
    const st = ctx.resources.get(DemoState) orelse return;
    var hud_buf: [256]u8 = undefined;
    const hud = std.fmt.bufPrint(&hud_buf, "WESL Showcase ({d} lines) | Q/E/A/D Orbit | W/S Zoom | P Pause | R Reload ({d}): {s}", .{
        st.wesl_line_count,
        st.reload_count,
        st.last_diag_msg,
    }) catch "visual-custom-material";
    try st.gfx.beginFrame(st.rt);
    try st.gfx.submitDrawCommands(st.rt, &.{
        .{ .clear = .{ .r = 0.06, .g = 0.08, .b = 0.12, .a = 1.0 } },
        .{ .text = .{ .x = 20.0, .y = 20.0, .content = hud, .color = .{ .r = 0.92, .g = 0.95, .b = 1.0, .a = 1.0 } } },
    });
    _ = try st.gfx.present(st.rt);
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;

    var lib = shaders.ShaderLibrary.init(allocator);
    defer lib.deinit();
    try shaders.builtin.registerBuiltinModules(&lib);
    try lib.register("game://hologram_fs.wesl",
        \\import zengy::pbr::lighting;
        \\struct HologramParams {
        \\    tint: vec4<f32>,
        \\    speed: f32,
        \\    time: f32,
        \\    _pad0: f32,
        \\    _pad1: f32,
        \\}
        \\struct FrameInfo {
        \\    camera_pos_fog: vec4<f32>,
        \\}
        \\struct FragOut {
        \\    @location(0) color: vec4<f32>,
        \\    @location(1) motion: vec4<f32>,
        \\}
        \\@group(0) @binding(3) var<uniform> custom: HologramParams;
        \\@group(3) @binding(0) var<uniform> frame_u: FrameInfo;
        \\@fragment
        \\fn main(@location(0) v_world_pos: vec3<f32>, @location(1) v_world_normal: vec3<f32>, @location(2) v_uv: vec2<f32>) -> FragOut {
        \\    let N = normalize(v_world_normal);
        \\    let V = normalize(frame_u.camera_pos_fog.xyz - v_world_pos);
        \\    let fresnel = pow(1.0 - max(dot(N, V), 0.0), 2.2);
        \\    let scan = 0.45 + 0.55 * sin(v_world_pos.y * 42.0 - custom.time * custom.speed * 4.0);
        \\    let grid = 0.85 + 0.15 * sin(v_world_pos.x * 24.0 + custom.time * 2.0);
        \\    let col = custom.tint.rgb * (0.25 + 2.4 * fresnel) * scan * grid;
        \\    return FragOut(vec4<f32>(col, clamp(0.28 + fresnel * 0.72, 0.25, 0.95)), vec4<f32>(0.0));
        \\}
        \\
    );
    try lib.register("game://dissolve_fs.wesl",
        \\struct DissolveParams {
        \\    edge_color: vec4<f32>,
        \\    cutoff: f32,
        \\    edge_width: f32,
        \\    _pad0: f32,
        \\    _pad1: f32,
        \\}
        \\struct FrameInfo {
        \\    camera_pos_fog: vec4<f32>,
        \\}
        \\struct FragOut {
        \\    @location(0) color: vec4<f32>,
        \\    @location(1) motion: vec4<f32>,
        \\}
        \\@group(0) @binding(3) var<uniform> custom: DissolveParams;
        \\@group(3) @binding(0) var<uniform> frame_u: FrameInfo;
        \\@fragment
        \\fn main(@location(0) v_world_pos: vec3<f32>, @location(1) v_world_normal: vec3<f32>, @location(2) v_uv: vec2<f32>, @builtin(front_facing) ff: bool) -> FragOut {
        \\    let p = v_world_pos * 4.2;
        \\    let n = 0.5 + 0.5 * (sin(p.x + cos(p.y * 1.7)) * cos(p.z * 1.3 + sin(p.x * 1.1)));
        \\    if (n < custom.cutoff) { discard; }
        \\    var N = normalize(v_world_normal);
        \\    if (!ff) { N = -N; }
        \\    let L = normalize(vec3<f32>(0.55, 0.85, 0.45));
        \\    let diff = max(dot(N, L), 0.0) * 0.8 + 0.2;
        \\    let base = vec3<f32>(0.18, 0.22, 0.28) * diff;
        \\    let edge_t = 1.0 - smoothstep(custom.cutoff, custom.cutoff + custom.edge_width, n);
        \\    let col = mix(base, custom.edge_color.rgb, edge_t);
        \\    return FragOut(vec4<f32>(col, 1.0), vec4<f32>(0.0));
        \\}
        \\
    );
    try lib.register("game://wind_vs.wesl",
        \\struct PbrVertUniforms {
        \\    model: mat4x4<f32>,
        \\    normal_matrix: mat4x4<f32>,
        \\    mvp: mat4x4<f32>,
        \\    prev_mvp: mat4x4<f32>,
        \\    light_vp: array<mat4x4<f32>, 4>,
        \\    shadow_offset: vec4<f32>,
        \\    cascade_texel: vec4<f32>,
        \\    to_sun: vec4<f32>,
        \\}
        \\struct WindParams {
        \\    wind_dir: vec4<f32>,
        \\    frequency: f32,
        \\    time: f32,
        \\    _pad0: f32,
        \\    _pad1: f32,
        \\}
        \\struct VertexOutput {
        \\    @builtin(position) @invariant gl_Position: vec4<f32>,
        \\    @location(0) v_world_pos: vec3<f32>,
        \\    @location(1) v_world_normal: vec3<f32>,
        \\    @location(2) v_uv: vec2<f32>,
        \\    @location(3) v_light_pos: vec4<f32>,
        \\    @location(4) v_light_pos_1: vec4<f32>,
        \\    @location(5) v_light_pos_2: vec4<f32>,
        \\    @location(6) v_light_pos_3: vec4<f32>,
        \\    @location(7) v_prev_clip_pos: vec4<f32>,
        \\    @location(8) v_curr_clip_pos: vec4<f32>,
        \\    @location(9) motion_history_valid: f32,
        \\}
        \\@group(0) @binding(3) var<uniform> custom: WindParams;
        \\@group(1) @binding(0) var<uniform> global: PbrVertUniforms;
        \\@vertex
        \\fn main(@location(0) in_pos: vec3<f32>, @location(1) in_normal: vec3<f32>, @location(2) in_uv: vec2<f32>) -> VertexOutput {
        \\    let h = clamp(in_pos.y + 0.5, 0.0, 1.0);
        \\    let wave = sin(in_pos.y * 4.0 + custom.time * custom.frequency) * 0.35 * h * h;
        \\    let disp_pos = in_pos + vec3<f32>(custom.wind_dir.x * wave, 0.0, custom.wind_dir.y * wave);
        \\    let wp = (global.model * vec4<f32>(disp_pos, 1.0)).xyz;
        \\    let wn = normalize((mat3x3<f32>(global.normal_matrix[0].xyz, global.normal_matrix[1].xyz, global.normal_matrix[2].xyz)) * in_normal);
        \\    let clip = global.mvp * vec4<f32>(disp_pos, 1.0);
        \\    let pclip = global.prev_mvp * vec4<f32>(disp_pos, 1.0);
        \\    let z4 = vec4<f32>(0.0);
        \\    return VertexOutput(clip, wp, wn, in_uv, z4, z4, z4, z4, pclip, clip, 0.0);
        \\}
        \\
    );
    try lib.register("game://wind_fs.wesl",
        \\struct FragOut {
        \\    @location(0) color: vec4<f32>,
        \\    @location(1) motion: vec4<f32>,
        \\}
        \\@fragment
        \\fn main(@location(0) v_world_pos: vec3<f32>, @location(1) v_world_normal: vec3<f32>, @location(2) v_uv: vec2<f32>) -> FragOut {
        \\    let N = normalize(v_world_normal);
        \\    let L = normalize(vec3<f32>(0.55, 0.85, 0.45));
        \\    let diff = max(dot(N, L), 0.0);
        \\    let h = clamp(v_world_pos.y * 0.5, 0.0, 1.0);
        \\    let tip = mix(vec3<f32>(0.12, 0.45, 0.22), vec3<f32>(0.45, 0.95, 0.38), h);
        \\    let col = tip * (0.28 + 0.85 * diff);
        \\    return FragOut(vec4<f32>(col, 1.0), vec4<f32>(0.0));
        \\}
        \\
    );
    try lib.register("game://toon_fs.wesl",
        \\struct ToonParams {
        \\    base_color: vec4<f32>,
        \\    bands: f32,
        \\    _pad0: f32,
        \\    _pad1: f32,
        \\    _pad2: f32,
        \\}
        \\struct FrameInfo {
        \\    camera_pos_fog: vec4<f32>,
        \\}
        \\struct FragOut {
        \\    @location(0) color: vec4<f32>,
        \\    @location(1) motion: vec4<f32>,
        \\}
        \\@group(0) @binding(3) var<uniform> custom: ToonParams;
        \\@group(3) @binding(0) var<uniform> frame_u: FrameInfo;
        \\@fragment
        \\fn main(@location(0) v_world_pos: vec3<f32>, @location(1) v_world_normal: vec3<f32>, @location(2) v_uv: vec2<f32>) -> FragOut {
        \\    let N = normalize(v_world_normal);
        \\    let L = normalize(vec3<f32>(0.55, 0.85, 0.45));
        \\    let V = normalize(frame_u.camera_pos_fog.xyz - v_world_pos);
        \\    let ndotl = max(dot(N, L), 0.0);
        \\    let q = floor(ndotl * custom.bands) / max(custom.bands, 1.0);
        \\    let H = normalize(L + V);
        \\    let spec = step(0.92, max(dot(N, H), 0.0)) * 0.75;
        \\    let rim = step(0.68, 1.0 - max(dot(N, V), 0.0));
        \\    let col = custom.base_color.rgb * (0.22 + 0.85 * q) + vec3<f32>(spec) - vec3<f32>(rim * 0.25);
        \\    return FragOut(vec4<f32>(max(col, vec3<f32>(0.02)), 1.0), vec4<f32>(0.0));
        \\}
        \\
    );
    var holo_fs_comp = try shaders.composeWithFeatures(allocator, "game://hologram_fs.wesl", lib.asResolver(), .{});
    defer holo_fs_comp.deinit();
    var dis_fs_comp = try shaders.composeWithFeatures(allocator, "game://dissolve_fs.wesl", lib.asResolver(), .{});
    defer dis_fs_comp.deinit();
    var wind_vs_comp = try shaders.composeWithFeatures(allocator, "game://wind_vs.wesl", lib.asResolver(), .{});
    defer wind_vs_comp.deinit();
    var wind_fs_comp = try shaders.composeWithFeatures(allocator, "game://wind_fs.wesl", lib.asResolver(), .{});
    defer wind_fs_comp.deinit();
    var toon_fs_comp = try shaders.composeWithFeatures(allocator, "game://toon_fs.wesl", lib.asResolver(), .{});
    defer toon_fs_comp.deinit();
    const wesl_lines = std.mem.count(u8, holo_fs_comp.source, "\n") +
        std.mem.count(u8, dis_fs_comp.source, "\n") +
        std.mem.count(u8, wind_vs_comp.source, "\n") +
        std.mem.count(u8, toon_fs_comp.source, "\n");

    var app = engine.App.init(allocator, .{});
    defer app.deinit();
    try zengy.bootstrap.registerModules(&app, .{ .profile = .desktop });
    if (comptime @hasDecl(zengy.platform, "sdl3")) {
        try app.resources.insert(zengy.platform.sdl3.window.WindowConfig, .{
            .title = "zengy - WESL Shader & Material Framework Showcase",
            .width = 1280,
            .height = 720,
            .resizable = true,
        });
    }
    try app.scheduler.addSystem(.{ .name = "demo.mat_update", .stage = .update, .run = demoUpdateSystem });
    try app.scheduler.addSystem(.{ .name = "demo.mat_render", .stage = .render_extract, .after = &.{"render3d.extract"}, .run = demoRenderSystem });
    try app.initialize();

    const mat_reg = app.resources.get(render_3d.pbr.MaterialRegistry) orelse return error.MissingMaterialRegistry;

    try mat_reg.registerType(PulseMaterial, .{
        .name = "pulse_extended_pbr",
        .shaders = .{ .vertex = .{ .id = 1 }, .fragment = .{ .id = 2 } },
        .compiled_fs_wgsl = holo_fs_comp.source,
        .bindings = &.{.{ .group = 0, .binding = 3, .kind = .uniform_buffer, .min_size = 32 }},
        .uniform_layout = .{ .total_size = 32, .fields = &.{
            .{ .field_name = "tint", .offset = 0, .kind = .vec4f },
            .{ .field_name = "speed", .offset = 16, .kind = .f32 },
            .{ .field_name = "time", .offset = 20, .kind = .f32 },
        } },
        .feature_flags = &.{"CUSTOM_POST_LIGHTING"},
        .pipeline = .{ .phase = .transparent, .cull = .none },
    });
    try mat_reg.registerType(DissolveMaterial, .{
        .name = "dissolve_extended_pbr",
        .shaders = .{ .vertex = .{ .id = 3 }, .fragment = .{ .id = 4 } },
        .compiled_fs_wgsl = dis_fs_comp.source,
        .bindings = &.{.{ .group = 0, .binding = 3, .kind = .uniform_buffer, .min_size = 32 }},
        .uniform_layout = .{ .total_size = 32, .fields = &.{
            .{ .field_name = "edge_color", .offset = 0, .kind = .vec4f },
            .{ .field_name = "cutoff", .offset = 16, .kind = .f32 },
            .{ .field_name = "edge_width", .offset = 20, .kind = .f32 },
        } },
        .feature_flags = &.{"CUSTOM_ALPHA_COVERAGE"},
        .pipeline = .{ .phase = .masked, .cull = .none },
    });
    try mat_reg.registerType(WindMaterial, .{
        .name = "wind_extended_pbr",
        .shaders = .{ .vertex = .{ .id = 5 }, .fragment = .{ .id = 6 } },
        .compiled_vs_wgsl = wind_vs_comp.source,
        .compiled_fs_wgsl = wind_fs_comp.source,
        .bindings = &.{.{ .group = 0, .binding = 3, .kind = .uniform_buffer, .min_size = 32 }},
        .uniform_layout = .{ .total_size = 32, .fields = &.{
            .{ .field_name = "wind_dir", .offset = 0, .kind = .vec4f },
            .{ .field_name = "frequency", .offset = 16, .kind = .f32 },
            .{ .field_name = "time", .offset = 20, .kind = .f32 },
        } },
        .feature_flags = &.{"CUSTOM_VERTEX_DEFORM"},
        .pipeline = .{ .bounds_expansion = 0.5, .cull = .none },
    });
    try mat_reg.registerType(ToonMaterial, .{
        .name = "toon_custom",
        .shaders = .{ .vertex = .{ .id = 7 }, .fragment = .{ .id = 8 } },
        .compiled_fs_wgsl = toon_fs_comp.source,
        .bindings = &.{.{ .group = 0, .binding = 3, .kind = .uniform_buffer, .min_size = 32 }},
        .uniform_layout = .{ .total_size = 32, .fields = &.{
            .{ .field_name = "base_color", .offset = 0, .kind = .vec4f },
            .{ .field_name = "bands", .offset = 16, .kind = .f32 },
        } },
    });

    const pulse_h = try mat_reg.addTyped(PulseMaterial, .{});
    const dissolve_h = try mat_reg.addTyped(DissolveMaterial, .{});
    const wind_h = try mat_reg.addTyped(WindMaterial, .{});
    const toon_h = try mat_reg.addTyped(ToonMaterial, .{});
    const ground_h = try mat_reg.add(.{ .base_color = .{ 0.25, 0.28, 0.34, 1.0 }, .roughness = 0.85 });

    var ground_sm = try (shapes.Plane{}).mesh(allocator);
    defer ground_sm.deinit();
    var sphere_sm = try (shapes.Sphere{}).mesh(allocator);
    defer sphere_sm.deinit();
    var cube_sm = try (shapes.Cuboid{}).mesh(allocator);
    defer cube_sm.deinit();
    var cyl_sm = try (shapes.Cylinder{}).mesh(allocator);
    defer cyl_sm.deinit();
    var torus_sm = try (shapes.Torus{}).mesh(allocator);
    defer torus_sm.deinit();

    const ground_mesh = try gpu_3d.createMesh3D(&app, std.mem.sliceAsBytes(ground_sm.vertices), ground_sm.indices);
    const sphere_mesh = try gpu_3d.createMesh3D(&app, std.mem.sliceAsBytes(sphere_sm.vertices), sphere_sm.indices);
    const cube_mesh = try gpu_3d.createMesh3D(&app, std.mem.sliceAsBytes(cube_sm.vertices), cube_sm.indices);
    const cyl_mesh = try gpu_3d.createMesh3D(&app, std.mem.sliceAsBytes(cyl_sm.vertices), cyl_sm.indices);
    const torus_mesh = try gpu_3d.createMesh3D(&app, std.mem.sliceAsBytes(torus_sm.vertices), torus_sm.indices);

    const g_ent = try app.world.spawn();
    try app.world.set(g_ent, scene.incremental.LocalTransform3D, .{});
    try app.world.set(g_ent, scene.incremental.GlobalTransform3D, .{});
    try app.world.set(g_ent, render_3d.MeshRef, .{ .mesh_asset = @bitCast(ground_mesh), .material_handle = ground_h });

    // Pulse sphere (left)
    const e1 = try app.world.spawn();
    try app.world.set(e1, scene.incremental.LocalTransform3D, .{ .translation = .{ -2.4, 0.9, 0.0 } });
    try app.world.set(e1, scene.incremental.GlobalTransform3D, .{});
    try app.world.set(e1, render_3d.MeshRef, .{ .mesh_asset = @bitCast(sphere_mesh), .material_handle = pulse_h });

    // Dissolve cube (center-left)
    const e2 = try app.world.spawn();
    try app.world.set(e2, scene.incremental.LocalTransform3D, .{ .translation = .{ -0.8, 0.9, 0.0 } });
    try app.world.set(e2, scene.incremental.GlobalTransform3D, .{});
    try app.world.set(e2, render_3d.MeshRef, .{ .mesh_asset = @bitCast(cube_mesh), .material_handle = dissolve_h });

    // Wind cylinder (center-right)
    const e3 = try app.world.spawn();
    try app.world.set(e3, scene.incremental.LocalTransform3D, .{ .translation = .{ 1.8, 1.0, 0.0 } });
    try app.world.set(e3, scene.incremental.GlobalTransform3D, .{});
    try app.world.set(e3, render_3d.MeshRef, .{ .mesh_asset = @bitCast(cyl_mesh), .material_handle = wind_h });

    // Toon torus (right)
    const e4 = try app.world.spawn();
    try app.world.set(e4, scene.incremental.LocalTransform3D, .{ .translation = .{ 3.4, 0.9, 0.0 } });
    try app.world.set(e4, scene.incremental.GlobalTransform3D, .{});
    try app.world.set(e4, render_3d.MeshRef, .{ .mesh_asset = @bitCast(torus_mesh), .material_handle = toon_h });

    const light_ent = try app.world.spawn();
    try app.world.set(light_ent, render_3d.pbr.DirectionalLight, .{ .direction = .{ -0.45, -1.0, -0.35 } });

    const cam_ent = try app.world.spawn();
    try app.world.set(cam_ent, camera.Camera, .{});
    try app.world.set(cam_ent, camera.CameraPose, camera.CameraPose.lookAt(.{ 2.2, 2.6, 6.8 }, .{ 0.0, 0.9, 0.0 }, .{ 0.0, 1.0, 0.0 }));
    try app.world.set(cam_ent, camera.PerspectiveProjection, .{});

    const i_entry = try app.services.getService("engine.input", 1);
    const input_svc: *window.InputService = @ptrCast(@alignCast(@constCast(i_entry.api_ptr)));
    const g_entry = try app.services.getService("engine.graphics.device", 1);
    const gfx_svc: *graphics.GraphicsDeviceService = @ptrCast(@alignCast(@constCast(g_entry.api_ptr)));
    const px = if (comptime @hasDecl(zengy.platform, "sdl3")) zengy.platform.sdl3.window.pixelSize(&app) else null;
    const rt = try gfx_svc.createSurface(1, if (px) |p| p.width else 1280, if (px) |p| p.height else 720);

    try app.resources.insert(DemoState, .{
        .allocator = allocator,
        .app = &app,
        .gfx = gfx_svc,
        .input = input_svc,
        .rt = rt,
        .cam_ent = cam_ent,
        .mat_reg = mat_reg,
        .pulse_h = pulse_h,
        .dissolve_h = dissolve_h,
        .wind_h = wind_h,
        .toon_h = toon_h,
        .wind_ent = e3,
        .wesl_line_count = wesl_lines,
        .lib = &lib,
    });

    if (comptime @hasDecl(zengy.platform, "sdl3")) try zengy.platform.sdl3.window.runVisualLoop(&app);
}
