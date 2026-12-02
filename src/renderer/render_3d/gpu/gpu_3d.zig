//! GPU renderer for unlit 3D meshes and gizmos (`official.render.3d.gpu`).
//!
//! Draws meshes queued by the application and the lines/triangles produced by `official.gizmos`, using only the
//! neutral `graphics.gpu` contract. Register `module()` after the graphics provider (and after
//! `official.gizmos` if gizmos are used).

const std = @import("std");
const engine = @import("engine");
const graphics = @import("graphics");
const gizmos = @import("gizmos");
const render_3d = @import("render_3d");
const dev_tools = @import("dev_tools");
const prism = @import("prism");

pub const renderer = @import("renderer.zig");
pub const pbr_gpu = @import("pbr/gpu.zig");
pub const pbr_renderer = @import("pbr/renderer.zig");
pub const PbrRenderer = pbr_renderer.PbrRenderer;
pub const Renderer3D = renderer.Renderer3D;
pub const MeshHandle = renderer.MeshHandle;

pub const MODULE_OWNER_ID: u64 = 2015;
pub const PROVIDER_ID = "official.render.3d.gpu";

fn graphicsService(app: *engine.App) !*graphics.GraphicsDeviceService {
    return graphics.getDeviceService(app) orelse error.MissingGraphicsDevice;
}

fn submitGizmos(
    ctx: *anyopaque,
    params: gizmos.GizmoSubmitParams,
    depth_lines: []const gizmos.GizmoVertex,
    xray_lines: []const gizmos.GizmoVertex,
    solid_tris: []const gizmos.GizmoVertex,
) anyerror!void {
    const r3d: *Renderer3D = @ptrCast(@alignCast(ctx));
    try r3d.stageGizmos(params, depth_lines, xray_lines, solid_tris);
}

fn buildModule(raw_app: *anyopaque) !void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));
    const service = try graphicsService(app);
    try app.resources.insert(Renderer3D, Renderer3D.init(app.allocator));
    errdefer _ = app.resources.remove(Renderer3D);
    const r3d = app.resources.get(Renderer3D).?;
    try service.registerRenderer(r3d.worldRenderer());
    errdefer _ = service.unregisterRenderer("official.render.3d.gpu.world");
    try service.registerRenderer(r3d.gizmoRenderer());

    try app.resources.insert(PbrRenderer, try PbrRenderer.init(app.allocator, r3d));
    errdefer _ = app.resources.remove(PbrRenderer);
    const pbr = app.resources.get(PbrRenderer).?;
    try service.registerRenderer(pbr.frameRenderer());
}

fn profilerBegin(ctx: *anyopaque) void {
    const prof: *dev_tools.FrameProfilerService = @ptrCast(@alignCast(ctx));
    prof.beginFrame(0);
}

fn profilerRecord(ctx: *anyopaque, name: []const u8, category: pbr_renderer.TimingCategory, duration_ns: u64) void {
    const prof: *dev_tools.FrameProfilerService = @ptrCast(@alignCast(ctx));
    // The categories share their names with the profiler's, so the mapping cannot drift silently.
    const mapped = std.meta.stringToEnum(dev_tools.PassCategory, @tagName(category)) orelse .other;
    prof.recordPass(name, mapped, duration_ns);
}

fn profilerEnd(ctx: *anyopaque, frame_ns: u64) void {
    const prof: *dev_tools.FrameProfilerService = @ptrCast(@alignCast(ctx));
    prof.endFrame(frame_ns);
}

fn prismBeginFrame(ctx: ?*anyopaque, epoch: u64) !void {
    const pbr: *PbrRenderer = @ptrCast(@alignCast(ctx.?));
    try pbr.beginPrismGraph(epoch);
}
fn prismExecutePass(ctx: ?*anyopaque, view_id: prism.RenderViewId, pass: prism.PassDesc) !void {
    const pbr: *PbrRenderer = @ptrCast(@alignCast(ctx.?));
    try pbr.executePrismGraphPass(view_id, pass);
}
fn prismEndFrame(ctx: ?*anyopaque, epoch: u64) !void {
    const pbr: *PbrRenderer = @ptrCast(@alignCast(ctx.?));
    try pbr.endPrismGraph(epoch);
}

/// Hooks optional producers once every module is built.
fn startModule(raw_app: *anyopaque) !void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));
    const r3d = app.resources.get(Renderer3D) orelse return;
    if (app.resources.get(gizmos.GizmoService)) |giz| {
        giz.setBackend(.{ .ctx = r3d, .submitGizmos = submitGizmos });
    }
    // The frontend extracts lights, materials and cameras; this renderer is its PBR backend.
    if (app.resources.get(render_3d.Render3DService)) |frontend| {
        if (app.resources.get(PbrRenderer)) |pbr| frontend.setPbrBackend(pbr.vtable());
    }
    if (app.resources.get(PbrRenderer)) |pbr| {
        if (app.resources.get(dev_tools.FrameProfilerService)) |prof| {
            pbr.setTimingSink(.{ .ctx = prof, .begin_frame = profilerBegin, .record = profilerRecord, .end_frame = profilerEnd });
        }
    }
    // The PBR renderer consumes Prism's compiled schedule at each live recording group. Capabilities describe what
    // the renderer really does: hybrid lighting runs through GPU GI, compute is always available on wgpu, and no
    // hardware ray tracing or TAA is exposed.
    if (app.resources.get(prism.PrismService)) |psvc| {
        if (app.resources.get(PbrRenderer)) |pbr| {
            pbr.setPrismService(psvc);
            psvc.setBackend(.{
                .id = PROVIDER_ID,
                .capabilities = .{
                    .supports_hybrid_lighting = true,
                    .supports_ray_tracing = false,
                    .supports_taa = false,
                    .supports_compute = true,
                    .max_resolution_scale = 2.0,
                },
                .ctx = pbr,
                .begin_frame = prismBeginFrame,
                .execute_pass = prismExecutePass,
                .end_frame = prismEndFrame,
            });
        }
    }
}

fn stopModule(raw_app: *anyopaque) void {
    const app: *engine.App = @ptrCast(@alignCast(raw_app));
    if (app.resources.get(gizmos.GizmoService)) |giz| giz.setBackend(null);
    if (app.resources.get(render_3d.Render3DService)) |frontend| frontend.setPbrBackend(null);
    if (app.resources.get(PbrRenderer)) |pbr| pbr.setTimingSink(null);
    if (app.resources.get(prism.PrismService)) |psvc| {
        if (app.resources.get(PbrRenderer)) |pbr| pbr.clearPrismService(psvc);
        psvc.setBackend(null);
    }
    if (graphicsService(app)) |service| {
        _ = service.unregisterRenderer("official.render.3d.gpu.pbr");
        _ = service.unregisterRenderer("official.render.3d.gpu.world");
        _ = service.unregisterRenderer("official.render.3d.gpu.gizmos");
    } else |_| {}
    _ = app.resources.remove(PbrRenderer);
    _ = app.resources.remove(Renderer3D);
}

pub fn module() engine.Module {
    return .{
        .descriptor = .{
            .id = PROVIDER_ID,
            .version = "0.1.0",
            .required_capabilities = &.{"engine.graphics.device/1"},
        },
        .build = buildModule,
        .start = startModule,
        .stop = stopModule,
    };
}

pub fn rendererOf(app: *engine.App) ?*Renderer3D {
    return app.resources.get(Renderer3D);
}

/// Uploads a mesh: 32-byte vertices (position, normal, uv) and u32 indices.
pub fn createMesh3D(app: *engine.App, vertex_bytes: []const u8, indices: []const u32) !MeshHandle {
    const r3d = rendererOf(app) orelse return error.Render3DNotRegistered;
    return r3d.createMesh(try (try graphicsService(app)).gpuDevice(), vertex_bytes, indices);
}

pub fn destroyMesh3D(app: *engine.App, handle: MeshHandle) void {
    const r3d = rendererOf(app) orelse return;
    const service = graphicsService(app) catch return;
    r3d.destroyMesh(service.gpuDevice() catch return, handle);
}

/// Queues a mesh for the next presented frame, drawn with depth testing. `texture == null` uses white.
pub fn queueMeshDraw(app: *engine.App, mesh: MeshHandle, mvp: [16]f32, color: [4]f32, texture: ?graphics.TextureId) !void {
    const r3d = rendererOf(app) orelse return error.Render3DNotRegistered;
    try r3d.queueMesh(.{ .mesh = mesh, .mvp = mvp, .color = color, .texture = texture orelse 0 });
}

test "public API compiles" {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(renderer);
    // Force analysis of the PBR GPU graph so type errors surface even before the renderer uses it.
    std.testing.refAllDecls(pbr_gpu);
    _ = &pbr_gpu.Gpu.init;
    _ = &pbr_gpu.Gpu.deinit;
    _ = &pbr_gpu.Gpu.postfxFor;
    std.testing.refAllDecls(PbrRenderer);
    _ = &PbrRenderer.render;
    _ = &PbrRenderer.vtable;
    _ = &PbrRenderer.init;
    _ = &PbrRenderer.deinit;
    std.testing.refAllDecls(@import("pbr/layout.zig"));
    std.testing.refAllDecls(@import("pbr/util.zig"));
}
