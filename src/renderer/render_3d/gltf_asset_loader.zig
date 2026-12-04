//! glTF 2.0 & GLB AssetLoader, Sub-Asset Publisher & Runtime Bridge (`src/renderer/render_3d/gltf_asset_loader.zig`).
//!
//! Provides:
//! - `registerGltfLoaders(svc, owner_id)` registering `.gltf` and `.glb` `AssetLoaderVTable`s
//!   that resolve external relative buffer/image dependencies via `AssetLoadContext.loadDependency`
//!   and publish typed sub-assets (`#Mesh{i}/Primitive{j}`, `#Material{i}`, `#Texture{i}`,
//!   `#Skeleton{i}`, `#Animation{i}`, `#Scene{i}`) alongside the primary `GltfScene`.
//! - `GltfRuntimeBridge`: headless-safe runtime mapper between `AssetHandle` and
//!   `pbr.MaterialHandle` / mesh IDs / `AssetService.setGpuState`, reacting to
//!   `AssetEvent` (`.modified`, `.invalidated`, `.removed`) for hot reload and unload.

const std = @import("std");
const assets = @import("assets");
const gltf = @import("gltf.zig");
const pbr = @import("pbr.zig");

const gltf_loader_vtable = assets.AssetLoaderVTable{
    .load = loadGltfAsset,
};

/// Registers the `.gltf` and `.glb` asset loaders on `svc` under `owner_id`.
pub fn registerGltfLoaders(svc: *assets.AssetService, owner_id: u64) !void {
    try svc.registerLoader(.{
        .id = "render3d.gltf",
        .extension = ".gltf",
        .priority = 100,
        .owner_id = owner_id,
        .vtable = &gltf_loader_vtable,
    });
    try svc.registerLoader(.{
        .id = "render3d.glb",
        .extension = ".glb",
        .priority = 100,
        .owner_id = owner_id,
        .vtable = &gltf_loader_vtable,
    });
}

fn loadGltfAsset(ctx: *assets.AssetLoadContext, source: []const u8) anyerror!void {
    const chunks = try gltf.extractGlbChunks(source);

    var ext_buffers: std.ArrayList(gltf.ExternalBuffer) = .empty;
    defer ext_buffers.deinit(ctx.temp_allocator);

    const ImageDep = struct {
        index: usize,
        bytes: []const u8,
    };
    var ext_images: std.ArrayList(ImageDep) = .empty;
    defer ext_images.deinit(ctx.temp_allocator);

    // Pre-scan JSON for external relative buffer/image URIs and load them via AssetLoadContext.
    {
        var parsed = try std.json.parseFromSlice(std.json.Value, ctx.temp_allocator, chunks.json_bytes, .{});
        defer parsed.deinit();
        if (parsed.value != .object) return error.InvalidGltf;
        const root = parsed.value.object;

        if (root.get("buffers")) |bufs_val| {
            for (bufs_val.array.items) |b_val| {
                if (b_val.object.get("uri")) |uri_val| {
                    const uri = uri_val.string;
                    if (!std.mem.startsWith(u8, uri, "data:")) {
                        const dep_uri = try ctx.resolveRelativeUri(ctx.temp_allocator, uri);
                        const dep_handle = try ctx.loadDependency(dep_uri);
                        const dep_bytes = ctx.getDependencyBytes(dep_handle) orelse return error.MissingExternalBuffer;
                        try ext_buffers.append(ctx.temp_allocator, .{ .uri = uri, .bytes = dep_bytes });
                    }
                }
            }
        }

        if (root.get("images")) |imgs_val| {
            for (imgs_val.array.items, 0..) |img_val, ii| {
                if (img_val.object.get("uri")) |uri_val| {
                    const uri = uri_val.string;
                    if (!std.mem.startsWith(u8, uri, "data:")) {
                        const dep_uri = try ctx.resolveRelativeUri(ctx.temp_allocator, uri);
                        const dep_handle = try ctx.loadDependency(dep_uri);
                        if (ctx.getDependencyBytes(dep_handle)) |dep_bytes| {
                            try ext_images.append(ctx.temp_allocator, .{ .index = ii, .bytes = dep_bytes });
                        }
                    }
                }
            }
        }
    }

    var scene = try gltf.loadGltfSceneFromMemory(ctx.allocator, source, ext_buffers.items);
    var scene_owned_by_ctx = false;
    errdefer if (!scene_owned_by_ctx) scene.deinit();

    for (ext_images.items) |img_dep| {
        if (img_dep.index < scene.images.len and scene.images[img_dep.index].data == null) {
            scene.images[img_dep.index].data = try ctx.allocator.dupe(u8, img_dep.bytes);
        }
    }

    // Publish typed sub-assets with independent cloned ownership.
    for (scene.meshes, 0..) |mesh, mi| {
        for (mesh.primitives, 0..) |prim, pi| {
            const label = try std.fmt.allocPrint(ctx.temp_allocator, "Mesh{d}/Primitive{d}", .{ mi, pi });
            var mesh_copy = try prim.mesh_data.clone(ctx.allocator);
            var transferred = false;
            errdefer if (!transferred) mesh_copy.deinit();
            _ = try ctx.addTypedSubAssetValue(gltf.MeshData, label, "mesh/gltf", mesh_copy);
            transferred = true;
        }
    }

    for (scene.materials, 0..) |mat, mi| {
        const label = try std.fmt.allocPrint(ctx.temp_allocator, "Material{d}", .{mi});
        var mat_copy = try mat.clone(ctx.allocator);
        var transferred = false;
        errdefer if (!transferred) mat_copy.deinit(ctx.allocator);
        _ = try ctx.addTypedSubAssetValue(gltf.GltfMaterial, label, "material/gltf", mat_copy);
        transferred = true;
    }

    for (scene.textures, 0..) |tex, ti| {
        const label = try std.fmt.allocPrint(ctx.temp_allocator, "Texture{d}", .{ti});
        var tex_copy = try tex.clone(ctx.allocator);
        var transferred = false;
        errdefer if (!transferred) tex_copy.deinit(ctx.allocator);
        _ = try ctx.addTypedSubAssetValue(gltf.GltfTexture, label, "texture/gltf", tex_copy);
        transferred = true;
    }

    for (scene.skins, 0..) |skin, si| {
        const label = try std.fmt.allocPrint(ctx.temp_allocator, "Skeleton{d}", .{si});
        var skin_copy = try skin.clone(ctx.allocator);
        var transferred = false;
        errdefer if (!transferred) skin_copy.deinit(ctx.allocator);
        _ = try ctx.addTypedSubAssetValue(gltf.GltfSkin, label, "skeleton/gltf", skin_copy);
        transferred = true;
    }

    for (scene.animations, 0..) |anim, ai| {
        const label = try std.fmt.allocPrint(ctx.temp_allocator, "Animation{d}", .{ai});
        var anim_copy = try anim.clone(ctx.allocator);
        var transferred = false;
        errdefer if (!transferred) anim_copy.deinit(ctx.allocator);
        _ = try ctx.addTypedSubAssetValue(gltf.GltfAnimation, label, "animation/gltf", anim_copy);
        transferred = true;
    }

    for (scene.scenes, 0..) |sc, si| {
        const label = try std.fmt.allocPrint(ctx.temp_allocator, "Scene{d}", .{si});
        var sc_copy = try sc.clone(ctx.allocator);
        var transferred = false;
        errdefer if (!transferred) sc_copy.deinit(ctx.allocator);
        _ = try ctx.addTypedSubAssetValue(gltf.GltfSceneRoot, label, "scene_root/gltf", sc_copy);
        transferred = true;
    }

    try ctx.setPrimaryTyped(gltf.GltfScene, "scene/gltf", scene);
    scene_owned_by_ctx = true;
}

/// Headless-safe runtime bridge mapping glTF `AssetHandle`s to `pbr.MaterialHandle`s,
/// runtime mesh IDs, and `AssetService` GPU residency states, while reacting to
/// `AssetEvent` hot-reload and unload notifications.
pub const GltfRuntimeBridge = struct {
    allocator: std.mem.Allocator,
    material_by_asset: std.AutoHashMapUnmanaged(u64, pbr.MaterialHandle) = .empty,
    asset_by_material: std.AutoHashMapUnmanaged(u64, assets.AssetHandle) = .empty,
    mesh_by_asset: std.AutoHashMapUnmanaged(u64, u64) = .empty,
    asset_by_mesh: std.AutoHashMapUnmanaged(u64, assets.AssetHandle) = .empty,
    next_mesh_id: u64 = 1,
    reloaded_count: usize = 0,
    removed_count: usize = 0,

    pub fn init(allocator: std.mem.Allocator) GltfRuntimeBridge {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *GltfRuntimeBridge) void {
        self.material_by_asset.deinit(self.allocator);
        self.asset_by_material.deinit(self.allocator);
        self.mesh_by_asset.deinit(self.allocator);
        self.asset_by_mesh.deinit(self.allocator);
    }

    /// Converts a parsed `gltf.GltfMaterial` into a `pbr.StandardMaterial`.
    pub fn toStandardMaterial(gmat: *const gltf.GltfMaterial) pbr.StandardMaterial {
        return .{
            .base_color = gmat.base_color_factor,
            .emissive = .{ gmat.emissive_factor[0], gmat.emissive_factor[1], gmat.emissive_factor[2], 1.0 },
            .metallic = gmat.metallic_factor,
            .roughness = gmat.roughness_factor,
            .alpha_mode = gmat.alpha_mode,
            .alpha_cutoff = gmat.alpha_cutoff,
            .double_sided = gmat.double_sided,
            .base_color_tex = if (gmat.base_color_tex) |ti| @as(u64, ti) + 1 else 0,
            .metallic_roughness_tex = if (gmat.metallic_roughness_tex) |ti| @as(u64, ti) + 1 else 0,
            .normal_tex = if (gmat.normal_tex) |ti| @as(u64, ti) + 1 else 0,
            .ao_tex = if (gmat.occlusion_tex) |ti| @as(u64, ti) + 1 else 0,
            .emissive_tex = if (gmat.emissive_tex) |ti| @as(u64, ti) + 1 else 0,
        };
    }

    /// Registers a `gltf.GltfMaterial` sub-asset in `mat_reg` and records the bidirectional mapping.
    pub fn registerMaterial(
        self: *GltfRuntimeBridge,
        asset_svc: *const assets.AssetService,
        mat_reg: *pbr.MaterialRegistry,
        mat_asset_handle: assets.AssetHandle,
    ) !pbr.MaterialHandle {
        const key: u64 = @bitCast(mat_asset_handle);
        if (self.material_by_asset.get(key)) |existing| return existing;

        const gmat = asset_svc.getTyped(gltf.GltfMaterial, mat_asset_handle) orelse return error.InvalidAssetHandle;
        const mat_h = try mat_reg.add(toStandardMaterial(gmat));
        errdefer _ = mat_reg.remove(mat_h);

        try self.material_by_asset.put(self.allocator, key, mat_h);
        errdefer _ = self.material_by_asset.remove(key);
        try self.asset_by_material.put(self.allocator, @bitCast(mat_h), mat_asset_handle);
        return mat_h;
    }

    /// Registers a `gltf.MeshData` sub-asset and assigns a runtime mesh ID.
    pub fn registerMesh(
        self: *GltfRuntimeBridge,
        asset_svc: *const assets.AssetService,
        mesh_asset_handle: assets.AssetHandle,
    ) !u64 {
        const key: u64 = @bitCast(mesh_asset_handle);
        if (self.mesh_by_asset.get(key)) |existing| return existing;

        _ = asset_svc.getTyped(gltf.MeshData, mesh_asset_handle) orelse return error.InvalidAssetHandle;
        const mesh_id = self.next_mesh_id;
        self.next_mesh_id += 1;

        try self.mesh_by_asset.put(self.allocator, key, mesh_id);
        errdefer _ = self.mesh_by_asset.remove(key);
        try self.asset_by_mesh.put(self.allocator, mesh_id, mesh_asset_handle);
        return mesh_id;
    }

    pub fn getMaterialHandle(self: *const GltfRuntimeBridge, asset_handle: assets.AssetHandle) ?pbr.MaterialHandle {
        return self.material_by_asset.get(@bitCast(asset_handle));
    }

    pub fn getAssetForMaterial(self: *const GltfRuntimeBridge, mat_handle: pbr.MaterialHandle) ?assets.AssetHandle {
        return self.asset_by_material.get(@bitCast(mat_handle));
    }

    pub fn getMeshId(self: *const GltfRuntimeBridge, asset_handle: assets.AssetHandle) ?u64 {
        return self.mesh_by_asset.get(@bitCast(asset_handle));
    }

    pub fn getAssetForMesh(self: *const GltfRuntimeBridge, mesh_id: u64) ?assets.AssetHandle {
        return self.asset_by_mesh.get(mesh_id);
    }

    /// Marks `handle` as GPU-ready in `asset_svc`.
    pub fn markGpuReady(_: *GltfRuntimeBridge, asset_svc: *assets.AssetService, handle: assets.AssetHandle) bool {
        return asset_svc.setGpuState(handle, .gpu_ready);
    }

    /// Marks `handle` as CPU-only in `asset_svc`.
    pub fn markCpuOnly(_: *GltfRuntimeBridge, asset_svc: *assets.AssetService, handle: assets.AssetHandle) bool {
        return asset_svc.setGpuState(handle, .cpu_only);
    }

    /// Returns `true` when `handle`'s GPU residency state is `.gpu_ready`.
    pub fn isGpuReady(_: *const GltfRuntimeBridge, asset_svc: *const assets.AssetService, handle: assets.AssetHandle) bool {
        return asset_svc.getGpuState(handle) == .gpu_ready;
    }

    /// Processes asset lifecycle events, updating or removing tracked materials/meshes
    /// and resetting GPU residency to `.cpu_only` when an asset is modified or invalidated.
    pub fn processEvents(
        self: *GltfRuntimeBridge,
        asset_svc: *assets.AssetService,
        mat_reg: *pbr.MaterialRegistry,
        evs: []const assets.AssetEvent,
    ) void {
        for (evs) |ev| {
            const key: u64 = @bitCast(ev.handle);
            switch (ev.kind) {
                .modified, .invalidated => {
                    if (self.material_by_asset.get(key)) |mat_h| {
                        _ = asset_svc.setGpuState(ev.handle, .cpu_only);
                        if (asset_svc.getTyped(gltf.GltfMaterial, ev.handle)) |gmat| {
                            _ = mat_reg.update(mat_h, toStandardMaterial(gmat));
                        }
                        self.reloaded_count += 1;
                    } else if (self.mesh_by_asset.contains(key)) {
                        _ = asset_svc.setGpuState(ev.handle, .cpu_only);
                        self.reloaded_count += 1;
                    }
                },
                .removed => {
                    if (self.material_by_asset.fetchRemove(key)) |kv| {
                        _ = self.asset_by_material.remove(@bitCast(kv.value));
                        _ = mat_reg.remove(kv.value);
                        self.removed_count += 1;
                    } else if (self.mesh_by_asset.fetchRemove(key)) |kv| {
                        _ = self.asset_by_mesh.remove(kv.value);
                        self.removed_count += 1;
                    }
                },
                .added, .loaded_with_dependencies, .failed => {},
            }
        }
    }

    /// Drains queued events from `asset_svc` and processes them.
    pub fn pollEvents(
        self: *GltfRuntimeBridge,
        asset_svc: *assets.AssetService,
        mat_reg: *pbr.MaterialRegistry,
    ) !usize {
        var drained: std.ArrayList(assets.AssetEvent) = .empty;
        defer drained.deinit(self.allocator);
        try asset_svc.drainEvents(&drained);
        self.processEvents(asset_svc, mat_reg, drained.items);
        return drained.items.len;
    }
};
