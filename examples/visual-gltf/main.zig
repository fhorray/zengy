//! Visual glTF 2.0 / GLB Runtime Bridge Demo (`examples/visual-gltf/main.zig`).
//!
//! Loads a `.glb` from `--glb <path>` via `FilesystemAssetSource` or falls back to
//! a built-in procedural GLB in `MemoryAssetSource` (`"memory://models/demo_character.glb"`),
//! uploads meshes/materials through `GltfRuntimeBridge`, spawns the scene with
//! `render_3d.spawnGltfScene`, and orbits `Camera3D` around the model.
//!
//! Run with: `zig build run-visual-gltf -Dzengy-profile=desktop`

const std = @import("std");
const zengy = @import("zengy");
const engine = @import("engine");
const assets = @import("assets");
const window = @import("window");
const window_sdl3 = @import("window_sdl3");
const graphics = @import("graphics");
const gpu_3d = @import("gpu_3d");
const camera = @import("camera");
const render_3d = @import("render_3d");

const DemoGltfState = struct {
    allocator: std.mem.Allocator,
    app: *engine.App,
    gfx: *graphics.GraphicsDeviceService,
    input: *window.InputService,
    rt: graphics.RenderTargetHandle,
    bridge: *render_3d.GltfRuntimeBridge,
    cam_entity: engine.EntityHandle,
    elapsed: f32 = 0.0,
    orbit_radius: f32 = 4.0,
    hud_label: []const u8,
};

const GpuHookCtx = struct {
    app: *engine.App,

    fn uploadMesh(ctx_ptr: *anyopaque, mesh: *const render_3d.gltf.MeshData) anyerror!u64 {
        const self: *@This() = @ptrCast(@alignCast(ctx_ptr));
        var verts = try self.app.allocator.alloc(gpu_3d.Vertex3D, mesh.vertices.len);
        defer self.app.allocator.free(verts);
        for (mesh.vertices, 0..) |v, i| {
            verts[i] = .{
                .position = v.position,
                .normal = v.normal,
                .uv = v.uv,
            };
        }
        const h = try gpu_3d.uploadMesh(self.app, verts, mesh.indices);
        return @bitCast(h);
    }

    fn destroyMesh(ctx_ptr: *anyopaque, gpu_h: u64) void {
        const self: *@This() = @ptrCast(@alignCast(ctx_ptr));
        gpu_3d.destroyMesh(self.app, @bitCast(gpu_h));
    }

    fn uploadTexture(
        _: *anyopaque,
        _: *const render_3d.gltf.GltfTexture,
        _: ?*const render_3d.gltf.GltfImage,
        _: render_3d.ColorSpace,
    ) anyerror!u64 {
        return 0;
    }

    fn destroyTexture(_: *anyopaque, _: u64) void {}
};

fn buildProceduralGlb(allocator: std.mem.Allocator) ![]u8 {
    // 8 vertices of a unit cube, 12 triangles (36 u16 indices).
    const positions = [_][3]f32{
        .{ -0.5, -0.5, 0.5 },  .{ 0.5, -0.5, 0.5 },  .{ 0.5, 0.5, 0.5 },  .{ -0.5, 0.5, 0.5 },
        .{ -0.5, -0.5, -0.5 }, .{ 0.5, -0.5, -0.5 }, .{ 0.5, 0.5, -0.5 }, .{ -0.5, 0.5, -0.5 },
    };
    const indices = [_]u16{
        0, 1, 2, 2, 3, 0, // front
        1, 5, 6, 6, 2, 1, // right
        5, 4, 7, 7, 6, 5, // back
        4, 0, 3, 3, 7, 4, // left
        3, 2, 6, 6, 7, 3, // top
        4, 5, 1, 1, 0, 4, // bottom
    };

    const pos_bytes = std.mem.sliceAsBytes(&positions);
    const idx_bytes = std.mem.sliceAsBytes(&indices);
    const raw_bin_len = pos_bytes.len + idx_bytes.len;
    const bin_pad = (4 - (raw_bin_len % 4)) % 4;
    const bin_len = raw_bin_len + bin_pad;

    const json_str = try std.fmt.allocPrint(
        allocator,
        \\{{"asset":{{"version":"2.0"}},"scene":0,"scenes":[{{"nodes":[0]}}],"nodes":[{{"mesh":0,"name":"DemoCube"}}],"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0}},"indices":1}}]}}],"buffers":[{{"byteLength":{d}}}],"bufferViews":[{{"buffer":0,"byteOffset":0,"byteLength":{d}}},{{"buffer":0,"byteOffset":{d},"byteLength":{d}}}],"accessors":[{{"bufferView":0,"componentType":5126,"count":8,"type":"VEC3","min":[-0.5,-0.5,-0.5],"max":[0.5,0.5,0.5]}},{{"bufferView":1,"componentType":5123,"count":36,"type":"SCALAR"}}]}}
    ,
        .{ raw_bin_len, pos_bytes.len, pos_bytes.len, idx_bytes.len },
    );
    defer allocator.free(json_str);

    const json_pad = (4 - (json_str.len % 4)) % 4;
    const json_chunk_len = json_str.len + json_pad;
    const total_len: u32 = @intCast(12 + 8 + json_chunk_len + 8 + bin_len);

    var out = try allocator.alloc(u8, total_len);
    var off: usize = 0;

    // GLB header: magic ("glTF"), version (2), length.
    std.mem.writeInt(u32, out[off..][0..4], 0x46546C67, .little);
    off += 4;
    std.mem.writeInt(u32, out[off..][0..4], 2, .little);
    off += 4;
    std.mem.writeInt(u32, out[off..][0..4], total_len, .little);
    off += 4;

    // JSON chunk.
    std.mem.writeInt(u32, out[off..][0..4], @intCast(json_chunk_len), .little);
    off += 4;
    std.mem.writeInt(u32, out[off..][0..4], 0x4E4F534A, .little);
    off += 4;
    @memcpy(out[off..][0..json_str.len], json_str);
    off += json_str.len;
    @memset(out[off..][0..json_pad], ' ');
    off += json_pad;

    // BIN chunk.
    std.mem.writeInt(u32, out[off..][0..4], @intCast(bin_len), .little);
    off += 4;
    std.mem.writeInt(u32, out[off..][0..4], 0x004E4942, .little);
    off += 4;
    @memcpy(out[off..][0..pos_bytes.len], pos_bytes);
    off += pos_bytes.len;
    @memcpy(out[off..][0..idx_bytes.len], idx_bytes);
    off += idx_bytes.len;
    @memset(out[off..][0..bin_pad], 0);

    return out;
}

fn updateGltfSystem(ctx: *engine.SystemContext) !void {
    const st = ctx.resources.get(DemoGltfState) orelse return;
    st.elapsed += ctx.dt;

    if (st.input.isKeyDown(26) or st.input.isKeyDown(82)) st.orbit_radius = @max(1.5, st.orbit_radius - 3.0 * ctx.dt);
    if (st.input.isKeyDown(22) or st.input.isKeyDown(81)) st.orbit_radius = @min(20.0, st.orbit_radius + 3.0 * ctx.dt);

    if (ctx.world.get(st.cam_entity, camera.CameraPose)) |pose| {
        const angle = st.elapsed * 0.6;
        pose.position = .{
            @sin(angle) * st.orbit_radius,
            st.orbit_radius * 0.45,
            @cos(angle) * st.orbit_radius,
        };
        pose.yaw = -angle;
        pose.pitch = -0.35;
    }
}

fn renderGltfSystem(ctx: *engine.SystemContext) !void {
    const st = ctx.resources.get(DemoGltfState) orelse return;
    const r3d = ctx.resources.get(render_3d.Render3DService) orelse return;

    const px = window_sdl3.pixelSize(st.app);
    const px_w: u32 = if (px) |p| p.width else 1280;
    const px_h: u32 = if (px) |p| p.height else 720;
    if (ctx.resources.get(camera.CameraService)) |cam_svc| {
        cam_svc.setPrimaryTargetSize(px_w, px_h);
    }
    r3d.setViewportSize(@floatFromInt(px_w), @floatFromInt(px_h));

    try st.gfx.beginFrame(st.rt);
    try st.gfx.submitDrawCommands(st.rt, &.{
        .{ .clear = .{ .r = 0.06, .g = 0.08, .b = 0.12, .a = 1.0 } },
        .{ .text = .{
            .x = 20.0,
            .y = 20.0,
            .content = st.hud_label,
            .color = .{ .r = 0.92, .g = 0.95, .b = 1.0, .a = 1.0 },
        } },
    });

    for (r3d.extracted_draws.items) |draw| {
        if (st.bridge.getGpuMeshByLogicalId(@bitCast(draw.mesh_asset))) |gpu_h| {
            const mesh_handle: gpu_3d.MeshHandle = @bitCast(gpu_h);
            try gpu_3d.queueMeshDraw(st.app, mesh_handle, draw.mvp_matrix.m, draw.color, null);
        }
    }

    _ = try st.gfx.present(st.rt);
}

pub fn main() !void {
    var gpa: std.heap.DebugAllocator(.{}) = .init;
    defer {
        if (gpa.deinit() == .leak) std.debug.print("[visual-gltf] WARNING: memory leak detected\n", .{});
    }
    const allocator = gpa.allocator();

    const args = try std.process.argsAlloc(allocator);
    defer std.process.argsFree(allocator, args);

    var glb_path: ?[]const u8 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--glb") and i + 1 < args.len) {
            glb_path = args[i + 1];
            i += 1;
        }
    }

    var app = engine.App.init(allocator, .{});
    defer app.deinit();

    try zengy.bootstrap.registerModules(&app, .{ .profile = .desktop });

    try app.resources.insert(window_sdl3.WindowConfig, .{
        .title = "Zengy — Visual glTF 2.0 / GLB Demo",
        .width = 1280,
        .height = 720,
        .resizable = true,
    });

    try app.scheduler.addSystem(.{ .name = "visual_gltf.update", .stage = .update, .run = updateGltfSystem });
    try app.scheduler.addSystem(.{
        .name = "visual_gltf.render",
        .stage = .render_extract,
        .after = &.{"render3d.extract"},
        .run = renderGltfSystem,
    });

    try app.initialize();

    const i_entry = try app.services.getService("engine.input", 1);
    const input: *window.InputService = @ptrCast(@alignCast(@constCast(i_entry.api_ptr)));
    const g_entry = try app.services.getService("engine.graphics.device", 1);
    const gfx: *graphics.GraphicsDeviceService = @ptrCast(@alignCast(@constCast(g_entry.api_ptr)));
    const a_entry = try app.services.getService("engine.assets", 1);
    const asset_svc: *assets.AssetService = @ptrCast(@alignCast(@constCast(a_entry.api_ptr)));

    try render_3d.registerGltfLoaders(asset_svc);

    var mat_reg = try render_3d.pbr.MaterialRegistry.init(allocator);
    defer mat_reg.deinit();

    var bridge = render_3d.GltfRuntimeBridge.init(allocator);
    defer bridge.deinit();

    var hook_ctx: GpuHookCtx = .{ .app = &app };
    try bridge.setGpuHooks(.{
        .context = &hook_ctx,
        .upload_mesh = GpuHookCtx.uploadMesh,
        .destroy_mesh = GpuHookCtx.destroyMesh,
        .upload_texture = GpuHookCtx.uploadTexture,
        .destroy_texture = GpuHookCtx.destroyTexture,
    });

    var mem_src = assets.MemoryAssetSource.init(allocator);
    defer mem_src.deinit();
    var fs_src = assets.FilesystemAssetSource.init(allocator, ".");
    defer fs_src.deinit();

    var procedural_glb: ?[]u8 = null;
    defer if (procedural_glb) |buf| allocator.free(buf);

    const uri: []const u8 = if (glb_path) |p| blk: {
        try asset_svc.mountSource(fs_src.source());
        break :blk p;
    } else blk: {
        procedural_glb = try buildProceduralGlb(allocator);
        try mem_src.put("models/demo_character.glb", procedural_glb.?);
        try asset_svc.mountSource(mem_src.source());
        break :blk "memory://models/demo_character.glb";
    };

    const scene_handle = try asset_svc.load(render_3d.gltf.GltfScene, uri);
    try bridge.uploadScene(asset_svc, &mat_reg, scene_handle);
    _ = try render_3d.spawnGltfScene(&app.world, asset_svc, &bridge, scene_handle, .{});

    const cam_entity = try app.world.spawn();
    try app.world.insert(cam_entity, camera.Camera3D{
        .fov_y_deg = 55.0,
        .near_plane = 0.1,
        .far_plane = 200.0,
        .is_primary = true,
    });
    try app.world.insert(cam_entity, camera.CameraPose{
        .position = .{ 0.0, 1.8, 4.0 },
        .yaw = 0.0,
        .pitch = -0.35,
    });

    const hud_label = if (glb_path != null)
        "Zengy Visual glTF: Custom GLB (W/S zoom)"
    else
        "Zengy Visual glTF: Procedural GLB (W/S zoom, pass --glb <path>)";

    try app.resources.insert(DemoGltfState, .{
        .allocator = allocator,
        .app = &app,
        .gfx = gfx,
        .input = input,
        .rt = graphics.RenderTargetHandle{ .id = 1, .generation = 0 },
        .bridge = &bridge,
        .cam_entity = cam_entity,
        .hud_label = hud_label,
    });

    try app.run();
}
