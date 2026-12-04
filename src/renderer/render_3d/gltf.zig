//! glTF 2.0 & GLB Scene Importer & Procedural 3D Primitives (`src/renderer/render_3d/gltf.zig`).
//!
//! Provides:
//! - `Vertex3D`, `MeshData`, `createCubeMesh`, and `loadGltfFromMemory` (single-primitive fast path).
//! - Full GLB 2.0 + glTF 2.0 scene importer (`loadGltfSceneFromMemory` -> `GltfScene`)
//!   supporting multi-buffer (GLB BIN, base64 data URIs, external buffers), multi-mesh,
//!   multi-primitive (with morph target count, `JOINTS_0`, `WEIGHTS_0`), PBR materials,
//!   textures/images, node hierarchy, scenes, skins (`inverseBindMatrices`), and animations.

const std = @import("std");
const pbr = @import("pbr.zig");

pub const GLB_MAGIC: u32 = 0x46546C67; // "glTF"
pub const GLB_CHUNK_JSON: u32 = 0x4E4F534A; // "JSON"
pub const GLB_CHUNK_BIN: u32 = 0x004E4942; // "BIN\0"

pub const Vertex3D = extern struct {
    x: f32,
    y: f32,
    z: f32,
    nx: f32,
    ny: f32,
    nz: f32,
    u: f32,
    v: f32,
};

pub const MeshData = struct {
    allocator: std.mem.Allocator,
    vertices: []Vertex3D,
    indices: []u32,
    bounds_center: [3]f32,
    bounds_radius: f32,

    pub fn deinit(self: *MeshData) void {
        self.allocator.free(self.vertices);
        self.allocator.free(self.indices);
    }

    /// Deep-copies vertex and index buffers into `allocator`.
    pub fn clone(self: *const MeshData, allocator: std.mem.Allocator) !MeshData {
        const verts = try allocator.dupe(Vertex3D, self.vertices);
        errdefer allocator.free(verts);
        const inds = try allocator.dupe(u32, self.indices);
        return .{
            .allocator = allocator,
            .vertices = verts,
            .indices = inds,
            .bounds_center = self.bounds_center,
            .bounds_radius = self.bounds_radius,
        };
    }
};

/// External buffer slice matched by glTF buffer `uri`.
pub const ExternalBuffer = struct {
    uri: []const u8,
    bytes: []const u8,
};

/// Extracted GLB container chunks (or raw JSON if not a GLB container).
pub const GlbChunks = struct {
    json_bytes: []const u8,
    bin_bytes: ?[]const u8,
};

/// A single renderable primitive within a `GltfMesh`.
pub const GltfPrimitive = struct {
    name: ?[]u8 = null,
    mesh_data: MeshData,
    material_index: ?usize = null,
    morph_target_count: usize = 0,
    joint_indices: ?[][4]u16 = null,
    joint_weights: ?[][4]f32 = null,

    pub fn deinit(self: *GltfPrimitive, allocator: std.mem.Allocator) void {
        if (self.name) |n| allocator.free(n);
        self.mesh_data.deinit();
        if (self.joint_indices) |ji| allocator.free(ji);
        if (self.joint_weights) |jw| allocator.free(jw);
    }
};

/// A glTF mesh containing one or more primitives.
pub const GltfMesh = struct {
    name: ?[]u8 = null,
    primitives: []GltfPrimitive = &.{},

    pub fn deinit(self: *GltfMesh, allocator: std.mem.Allocator) void {
        if (self.name) |n| allocator.free(n);
        for (self.primitives) |*prim| prim.deinit(allocator);
        if (self.primitives.len > 0) allocator.free(self.primitives);
    }
};

/// Parsed glTF 2.0 PBR metallic-roughness material.
pub const GltfMaterial = struct {
    name: ?[]u8 = null,
    base_color_factor: [4]f32 = .{ 1.0, 1.0, 1.0, 1.0 },
    metallic_factor: f32 = 1.0,
    roughness_factor: f32 = 1.0,
    emissive_factor: [3]f32 = .{ 0.0, 0.0, 0.0 },
    alpha_mode: pbr.AlphaMode = .opaque_,
    alpha_cutoff: f32 = 0.5,
    double_sided: bool = false,
    base_color_tex: ?usize = null,
    metallic_roughness_tex: ?usize = null,
    normal_tex: ?usize = null,
    occlusion_tex: ?usize = null,
    emissive_tex: ?usize = null,

    pub fn deinit(self: *GltfMaterial, allocator: std.mem.Allocator) void {
        if (self.name) |n| allocator.free(n);
    }

    pub fn clone(self: *const GltfMaterial, allocator: std.mem.Allocator) !GltfMaterial {
        var copy = self.*;
        copy.name = if (self.name) |n| try allocator.dupe(u8, n) else null;
        return copy;
    }
};

/// Parsed glTF 2.0 image descriptor and optional embedded byte payload.
pub const GltfImage = struct {
    name: ?[]u8 = null,
    uri: ?[]u8 = null,
    mime_type: ?[]u8 = null,
    buffer_view: ?usize = null,
    data: ?[]u8 = null,

    pub fn deinit(self: *GltfImage, allocator: std.mem.Allocator) void {
        if (self.name) |n| allocator.free(n);
        if (self.uri) |u| allocator.free(u);
        if (self.mime_type) |m| allocator.free(m);
        if (self.data) |d| allocator.free(d);
    }
};

/// Parsed glTF 2.0 texture referencing an image index and optional sampler index.
pub const GltfTexture = struct {
    name: ?[]u8 = null,
    source: ?usize = null,
    sampler: ?usize = null,

    pub fn deinit(self: *GltfTexture, allocator: std.mem.Allocator) void {
        if (self.name) |n| allocator.free(n);
    }

    pub fn clone(self: *const GltfTexture, allocator: std.mem.Allocator) !GltfTexture {
        var copy = self.*;
        copy.name = if (self.name) |n| try allocator.dupe(u8, n) else null;
        return copy;
    }
};

/// Parsed glTF 2.0 scene graph node.
pub const GltfNode = struct {
    name: ?[]u8 = null,
    mesh: ?usize = null,
    skin: ?usize = null,
    children: []usize = &.{},
    translation: [3]f32 = .{ 0.0, 0.0, 0.0 },
    rotation: [4]f32 = .{ 0.0, 0.0, 0.0, 1.0 },
    scale: [3]f32 = .{ 1.0, 1.0, 1.0 },
    matrix: ?[16]f32 = null,

    pub fn deinit(self: *GltfNode, allocator: std.mem.Allocator) void {
        if (self.name) |n| allocator.free(n);
        if (self.children.len > 0) allocator.free(self.children);
    }
};

/// Parsed glTF 2.0 scene root listing top-level node indices.
pub const GltfSceneRoot = struct {
    name: ?[]u8 = null,
    nodes: []usize = &.{},

    pub fn deinit(self: *GltfSceneRoot, allocator: std.mem.Allocator) void {
        if (self.name) |n| allocator.free(n);
        if (self.nodes.len > 0) allocator.free(self.nodes);
    }

    pub fn clone(self: *const GltfSceneRoot, allocator: std.mem.Allocator) !GltfSceneRoot {
        const name_copy = if (self.name) |n| try allocator.dupe(u8, n) else null;
        errdefer if (name_copy) |n| allocator.free(n);
        const nodes_copy: []usize = if (self.nodes.len > 0) try allocator.dupe(usize, self.nodes) else &.{};
        return .{ .name = name_copy, .nodes = nodes_copy };
    }
};

/// Parsed glTF 2.0 skin (skeleton) with joint node indices and inverse bind matrices.
pub const GltfSkin = struct {
    name: ?[]u8 = null,
    skeleton_root: ?usize = null,
    joints: []usize = &.{},
    inverse_bind_matrices: [][16]f32 = &.{},

    pub fn deinit(self: *GltfSkin, allocator: std.mem.Allocator) void {
        if (self.name) |n| allocator.free(n);
        if (self.joints.len > 0) allocator.free(self.joints);
        if (self.inverse_bind_matrices.len > 0) allocator.free(self.inverse_bind_matrices);
    }

    pub fn clone(self: *const GltfSkin, allocator: std.mem.Allocator) !GltfSkin {
        const name_copy = if (self.name) |n| try allocator.dupe(u8, n) else null;
        errdefer if (name_copy) |n| allocator.free(n);
        const joints_copy: []usize = if (self.joints.len > 0) try allocator.dupe(usize, self.joints) else &.{};
        errdefer if (joints_copy.len > 0) allocator.free(joints_copy);
        const ibm_copy: [][16]f32 = if (self.inverse_bind_matrices.len > 0) try allocator.dupe([16]f32, self.inverse_bind_matrices) else &.{};
        return .{
            .name = name_copy,
            .skeleton_root = self.skeleton_root,
            .joints = joints_copy,
            .inverse_bind_matrices = ibm_copy,
        };
    }
};

/// Keyframe interpolation mode for glTF 2.0 animations.
pub const GltfAnimationInterpolation = enum {
    linear,
    step,
    cubicspline,
};

/// Animated node property target path.
pub const GltfAnimationPath = enum {
    translation,
    rotation,
    scale,
    weights,
};

/// Keyframe sampler holding input timestamps and flattened output values.
pub const GltfAnimationSampler = struct {
    input_times: []f32 = &.{},
    output_values: []f32 = &.{},
    interpolation: GltfAnimationInterpolation = .linear,

    pub fn deinit(self: *GltfAnimationSampler, allocator: std.mem.Allocator) void {
        if (self.input_times.len > 0) allocator.free(self.input_times);
        if (self.output_values.len > 0) allocator.free(self.output_values);
    }

    pub fn clone(self: *const GltfAnimationSampler, allocator: std.mem.Allocator) !GltfAnimationSampler {
        const times_copy: []f32 = if (self.input_times.len > 0) try allocator.dupe(f32, self.input_times) else &.{};
        errdefer if (times_copy.len > 0) allocator.free(times_copy);
        const vals_copy: []f32 = if (self.output_values.len > 0) try allocator.dupe(f32, self.output_values) else &.{};
        return .{
            .input_times = times_copy,
            .output_values = vals_copy,
            .interpolation = self.interpolation,
        };
    }
};

/// Animation channel binding a sampler to a target node and property path.
pub const GltfAnimationChannel = struct {
    sampler_index: usize,
    target_node: ?usize = null,
    path: GltfAnimationPath,
};

/// Parsed glTF 2.0 animation clip.
pub const GltfAnimation = struct {
    name: ?[]u8 = null,
    samplers: []GltfAnimationSampler = &.{},
    channels: []GltfAnimationChannel = &.{},

    pub fn deinit(self: *GltfAnimation, allocator: std.mem.Allocator) void {
        if (self.name) |n| allocator.free(n);
        for (self.samplers) |*s| s.deinit(allocator);
        if (self.samplers.len > 0) allocator.free(self.samplers);
        if (self.channels.len > 0) allocator.free(self.channels);
    }

    pub fn clone(self: *const GltfAnimation, allocator: std.mem.Allocator) !GltfAnimation {
        const name_copy = if (self.name) |n| try allocator.dupe(u8, n) else null;
        errdefer if (name_copy) |n| allocator.free(n);

        const samplers_copy: []GltfAnimationSampler = if (self.samplers.len > 0) try allocator.alloc(GltfAnimationSampler, self.samplers.len) else &.{};
        var cloned_samplers: usize = 0;
        errdefer {
            for (samplers_copy[0..cloned_samplers]) |*s| s.deinit(allocator);
            if (samplers_copy.len > 0) allocator.free(samplers_copy);
        }
        for (self.samplers, 0..) |s, i| {
            samplers_copy[i] = try s.clone(allocator);
            cloned_samplers += 1;
        }

        const channels_copy: []GltfAnimationChannel = if (self.channels.len > 0) try allocator.dupe(GltfAnimationChannel, self.channels) else &.{};
        return .{
            .name = name_copy,
            .samplers = samplers_copy,
            .channels = channels_copy,
        };
    }
};

/// Complete parsed glTF 2.0 / GLB scene container.
pub const GltfScene = struct {
    allocator: std.mem.Allocator,
    meshes: []GltfMesh = &.{},
    materials: []GltfMaterial = &.{},
    images: []GltfImage = &.{},
    textures: []GltfTexture = &.{},
    nodes: []GltfNode = &.{},
    scenes: []GltfSceneRoot = &.{},
    default_scene: ?usize = null,
    skins: []GltfSkin = &.{},
    animations: []GltfAnimation = &.{},

    pub fn deinit(self: *GltfScene) void {
        for (self.meshes) |*m| m.deinit(self.allocator);
        if (self.meshes.len > 0) self.allocator.free(self.meshes);

        for (self.materials) |*m| m.deinit(self.allocator);
        if (self.materials.len > 0) self.allocator.free(self.materials);

        for (self.images) |*img| img.deinit(self.allocator);
        if (self.images.len > 0) self.allocator.free(self.images);

        for (self.textures) |*t| t.deinit(self.allocator);
        if (self.textures.len > 0) self.allocator.free(self.textures);

        for (self.nodes) |*n| n.deinit(self.allocator);
        if (self.nodes.len > 0) self.allocator.free(self.nodes);

        for (self.scenes) |*s| s.deinit(self.allocator);
        if (self.scenes.len > 0) self.allocator.free(self.scenes);

        for (self.skins) |*sk| sk.deinit(self.allocator);
        if (self.skins.len > 0) self.allocator.free(self.skins);

        for (self.animations) |*a| a.deinit(self.allocator);
        if (self.animations.len > 0) self.allocator.free(self.animations);
    }
};

fn computeBounds(vertices: []const Vertex3D) struct { center: [3]f32, radius: f32 } {
    if (vertices.len == 0) return .{ .center = .{ 0, 0, 0 }, .radius = 0.0 };
    var min_p = [3]f32{ vertices[0].x, vertices[0].y, vertices[0].z };
    var max_p = min_p;
    for (vertices) |v| {
        min_p[0] = @min(min_p[0], v.x);
        min_p[1] = @min(min_p[1], v.y);
        min_p[2] = @min(min_p[2], v.z);
        max_p[0] = @max(max_p[0], v.x);
        max_p[1] = @max(max_p[1], v.y);
        max_p[2] = @max(max_p[2], v.z);
    }
    const cx = (min_p[0] + max_p[0]) * 0.5;
    const cy = (min_p[1] + max_p[1]) * 0.5;
    const cz = (min_p[2] + max_p[2]) * 0.5;
    var max_r2: f32 = 0.0;
    for (vertices) |v| {
        const dx = v.x - cx;
        const dy = v.y - cy;
        const dz = v.z - cz;
        max_r2 = @max(max_r2, dx * dx + dy * dy + dz * dz);
    }
    return .{ .center = .{ cx, cy, cz }, .radius = @sqrt(max_r2) };
}

fn readF32(bytes: []const u8, offset: usize) f32 {
    const bits = std.mem.readInt(u32, bytes[offset..][0..4], .little);
    return @bitCast(bits);
}

fn decodeBase64DataUri(allocator: std.mem.Allocator, uri: []const u8) ![]u8 {
    const marker = ";base64,";
    const pos = std.mem.indexOf(u8, uri, marker) orelse return error.UnsupportedBufferUri;
    const b64 = uri[pos + marker.len ..];
    const decoded_len = try std.base64.standard.Decoder.calcSizeForSlice(b64);
    const buf = try allocator.alloc(u8, decoded_len);
    errdefer allocator.free(buf);
    try std.base64.standard.Decoder.decode(buf, b64);
    return buf;
}

/// Extracts the JSON and optional BIN chunks from a GLB 2.0 binary, or returns raw JSON
/// when `bytes` does not begin with the GLB magic header.
pub fn extractGlbChunks(bytes: []const u8) !GlbChunks {
    if (bytes.len >= 4 and std.mem.readInt(u32, bytes[0..4], .little) == GLB_MAGIC) {
        if (bytes.len < 12) return error.InvalidGlb;
        const version = std.mem.readInt(u32, bytes[4..8], .little);
        if (version != 2) return error.UnsupportedGlbVersion;
        const total_len = std.mem.readInt(u32, bytes[8..12], .little);
        if (total_len < 12 or total_len > bytes.len) return error.InvalidGlb;

        var offset: usize = 12;
        var json_bytes: ?[]const u8 = null;
        var bin_bytes: ?[]const u8 = null;

        while (offset + 8 <= total_len) {
            const chunk_len = std.mem.readInt(u32, bytes[offset..][0..4], .little);
            const chunk_type = std.mem.readInt(u32, bytes[offset + 4 ..][0..4], .little);
            offset += 8;
            if (offset + chunk_len > total_len) return error.InvalidGlb;
            const payload = bytes[offset .. offset + chunk_len];
            offset += chunk_len;

            if (chunk_type == GLB_CHUNK_JSON) {
                if (json_bytes == null) json_bytes = payload;
            } else if (chunk_type == GLB_CHUNK_BIN) {
                if (bin_bytes == null) bin_bytes = payload;
            }
        }
        return .{
            .json_bytes = json_bytes orelse return error.InvalidGlb,
            .bin_bytes = bin_bytes,
        };
    }

    return .{
        .json_bytes = bytes,
        .bin_bytes = null,
    };
}

fn jsonAsF32(val: std.json.Value) !f32 {
    return switch (val) {
        .float => |f| @floatCast(f),
        .integer => |i| @floatFromInt(i),
        else => error.InvalidGltf,
    };
}

fn jsonAsUsize(val: std.json.Value) !usize {
    return switch (val) {
        .integer => |i| if (i >= 0) @intCast(i) else error.InvalidGltf,
        else => error.InvalidGltf,
    };
}

fn optName(allocator: std.mem.Allocator, obj: std.json.ObjectMap) !?[]u8 {
    if (obj.get("name")) |nv| {
        if (nv == .string) return try allocator.dupe(u8, nv.string);
    }
    return null;
}

const AccessorView = struct {
    bytes: []const u8,
    offset: usize,
    count: usize,
    stride: usize,
    component_type: i64,
    type_str: []const u8,
};

fn componentCountForType(type_str: []const u8) !usize {
    if (std.mem.eql(u8, type_str, "SCALAR")) return 1;
    if (std.mem.eql(u8, type_str, "VEC2")) return 2;
    if (std.mem.eql(u8, type_str, "VEC3")) return 3;
    if (std.mem.eql(u8, type_str, "VEC4")) return 4;
    if (std.mem.eql(u8, type_str, "MAT2")) return 4;
    if (std.mem.eql(u8, type_str, "MAT3")) return 9;
    if (std.mem.eql(u8, type_str, "MAT4")) return 16;
    return error.InvalidGltf;
}

fn componentByteSize(comp_type: i64) !usize {
    return switch (comp_type) {
        5120, 5121 => 1,
        5122, 5123 => 2,
        5125, 5126 => 4,
        else => error.InvalidGltf,
    };
}

fn resolveAccessorView(
    accessors: []const std.json.Value,
    buffer_views: []const std.json.Value,
    resolved_buffers: []const []const u8,
    acc_idx: usize,
) !AccessorView {
    if (acc_idx >= accessors.len) return error.InvalidGltf;
    const acc = accessors[acc_idx].object;
    const count = try jsonAsUsize(acc.get("count") orelse return error.InvalidGltf);
    const comp_type = (acc.get("componentType") orelse return error.InvalidGltf).integer;
    const type_str = (acc.get("type") orelse return error.InvalidGltf).string;
    const bv_idx = try jsonAsUsize(acc.get("bufferView") orelse return error.InvalidGltf);
    if (bv_idx >= buffer_views.len) return error.InvalidGltf;
    const bv = buffer_views[bv_idx].object;
    const buf_idx: usize = if (bv.get("buffer")) |b| try jsonAsUsize(b) else 0;
    if (buf_idx >= resolved_buffers.len) return error.InvalidGltf;
    const bv_off: usize = if (bv.get("byteOffset")) |o| try jsonAsUsize(o) else 0;
    const acc_off: usize = if (acc.get("byteOffset")) |o| try jsonAsUsize(o) else 0;
    const elem_size = (try componentCountForType(type_str)) * (try componentByteSize(comp_type));
    const stride: usize = if (bv.get("byteStride")) |s| try jsonAsUsize(s) else elem_size;
    const buf = resolved_buffers[buf_idx];
    const start_off = bv_off + acc_off;
    if (count > 0) {
        const last_end = start_off + (count - 1) * stride + elem_size;
        if (last_end > buf.len) return error.InvalidGltf;
    }
    return .{
        .bytes = buf,
        .offset = start_off,
        .count = count,
        .stride = stride,
        .component_type = comp_type,
        .type_str = type_str,
    };
}

fn readNormalizedComponentF32(bytes: []const u8, offset: usize, comp_type: i64) !f32 {
    return switch (comp_type) {
        5126 => readF32(bytes, offset),
        5121 => @as(f32, @floatFromInt(bytes[offset])) / 255.0,
        5123 => @as(f32, @floatFromInt(std.mem.readInt(u16, bytes[offset..][0..2], .little))) / 65535.0,
        else => error.InvalidGltf,
    };
}

fn parsePrimitive(
    allocator: std.mem.Allocator,
    prim: std.json.ObjectMap,
    accessors: []const std.json.Value,
    buffer_views: []const std.json.Value,
    resolved_buffers: []const []const u8,
) !GltfPrimitive {
    const attrs = (prim.get("attributes") orelse return error.InvalidGltf).object;
    const pos_acc_idx = try jsonAsUsize(attrs.get("POSITION") orelse return error.MissingPositionAttribute);
    const pos_view = try resolveAccessorView(accessors, buffer_views, resolved_buffers, pos_acc_idx);
    const vert_count = pos_view.count;

    const norm_view: ?AccessorView = if (attrs.get("NORMAL")) |nv|
        try resolveAccessorView(accessors, buffer_views, resolved_buffers, try jsonAsUsize(nv))
    else
        null;
    const uv_view: ?AccessorView = if (attrs.get("TEXCOORD_0")) |tv|
        try resolveAccessorView(accessors, buffer_views, resolved_buffers, try jsonAsUsize(tv))
    else
        null;

    const vertices = try allocator.alloc(Vertex3D, vert_count);
    errdefer allocator.free(vertices);

    for (0..vert_count) |vi| {
        const p_base = pos_view.offset + vi * pos_view.stride;
        var v = Vertex3D{
            .x = readF32(pos_view.bytes, p_base + 0),
            .y = readF32(pos_view.bytes, p_base + 4),
            .z = readF32(pos_view.bytes, p_base + 8),
            .nx = 0,
            .ny = 1,
            .nz = 0,
            .u = 0,
            .v = 0,
        };
        if (norm_view) |nv| {
            const base = nv.offset + vi * nv.stride;
            v.nx = readF32(nv.bytes, base + 0);
            v.ny = readF32(nv.bytes, base + 4);
            v.nz = readF32(nv.bytes, base + 8);
        }
        if (uv_view) |tv| {
            const base = tv.offset + vi * tv.stride;
            const csz = try componentByteSize(tv.component_type);
            v.u = try readNormalizedComponentF32(tv.bytes, base + 0, tv.component_type);
            v.v = try readNormalizedComponentF32(tv.bytes, base + csz, tv.component_type);
        }
        vertices[vi] = v;
    }

    var indices: []u32 = undefined;
    if (prim.get("indices")) |idx_val| {
        const idx_view = try resolveAccessorView(accessors, buffer_views, resolved_buffers, try jsonAsUsize(idx_val));
        indices = try allocator.alloc(u32, idx_view.count);
        errdefer allocator.free(indices);
        for (0..idx_view.count) |ii| {
            const off = idx_view.offset + ii * idx_view.stride;
            indices[ii] = switch (idx_view.component_type) {
                5123 => std.mem.readInt(u16, idx_view.bytes[off..][0..2], .little),
                5125 => std.mem.readInt(u32, idx_view.bytes[off..][0..4], .little),
                5121 => idx_view.bytes[off],
                else => return error.UnsupportedIndexType,
            };
        }
    } else {
        indices = try allocator.alloc(u32, vert_count);
        for (0..vert_count) |ii| indices[ii] = @intCast(ii);
    }
    errdefer allocator.free(indices);

    var joint_indices: ?[][4]u16 = null;
    errdefer if (joint_indices) |ji| allocator.free(ji);
    if (attrs.get("JOINTS_0")) |jv| {
        const j_view = try resolveAccessorView(accessors, buffer_views, resolved_buffers, try jsonAsUsize(jv));
        const ji = try allocator.alloc([4]u16, j_view.count);
        for (0..j_view.count) |vi| {
            const base = j_view.offset + vi * j_view.stride;
            switch (j_view.component_type) {
                5121 => {
                    ji[vi] = .{
                        j_view.bytes[base + 0],
                        j_view.bytes[base + 1],
                        j_view.bytes[base + 2],
                        j_view.bytes[base + 3],
                    };
                },
                5123 => {
                    ji[vi] = .{
                        std.mem.readInt(u16, j_view.bytes[base + 0 ..][0..2], .little),
                        std.mem.readInt(u16, j_view.bytes[base + 2 ..][0..2], .little),
                        std.mem.readInt(u16, j_view.bytes[base + 4 ..][0..2], .little),
                        std.mem.readInt(u16, j_view.bytes[base + 6 ..][0..2], .little),
                    };
                },
                else => {
                    allocator.free(ji);
                    return error.InvalidGltf;
                },
            }
        }
        joint_indices = ji;
    }

    var joint_weights: ?[][4]f32 = null;
    errdefer if (joint_weights) |jw| allocator.free(jw);
    if (attrs.get("WEIGHTS_0")) |wv| {
        const w_view = try resolveAccessorView(accessors, buffer_views, resolved_buffers, try jsonAsUsize(wv));
        const csz = try componentByteSize(w_view.component_type);
        const jw = try allocator.alloc([4]f32, w_view.count);
        errdefer allocator.free(jw);
        for (0..w_view.count) |vi| {
            const base = w_view.offset + vi * w_view.stride;
            jw[vi] = .{
                try readNormalizedComponentF32(w_view.bytes, base + 0 * csz, w_view.component_type),
                try readNormalizedComponentF32(w_view.bytes, base + 1 * csz, w_view.component_type),
                try readNormalizedComponentF32(w_view.bytes, base + 2 * csz, w_view.component_type),
                try readNormalizedComponentF32(w_view.bytes, base + 3 * csz, w_view.component_type),
            };
        }
        joint_weights = jw;
    }

    const material_index: ?usize = if (prim.get("material")) |mv| try jsonAsUsize(mv) else null;
    const morph_target_count: usize = if (prim.get("targets")) |tv| tv.array.items.len else 0;
    const bounds = computeBounds(vertices);

    return .{
        .name = null,
        .mesh_data = .{
            .allocator = allocator,
            .vertices = vertices,
            .indices = indices,
            .bounds_center = bounds.center,
            .bounds_radius = bounds.radius,
        },
        .material_index = material_index,
        .morph_target_count = morph_target_count,
        .joint_indices = joint_indices,
        .joint_weights = joint_weights,
    };
}

/// Loads a full glTF 2.0 or GLB 2.0 scene from memory, resolving GLB `BIN` chunks,
/// `;base64,` data URIs, and `external_buffers` by URI.
pub fn loadGltfSceneFromMemory(
    allocator: std.mem.Allocator,
    bytes: []const u8,
    external_buffers: ?[]const ExternalBuffer,
) !GltfScene {
    const chunks = try extractGlbChunks(bytes);
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, chunks.json_bytes, .{});
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidGltf;
    const root = parsed.value.object;

    // 1. Resolve buffers
    var owned_buffers: std.ArrayList([]u8) = .empty;
    defer {
        for (owned_buffers.items) |b| allocator.free(b);
        owned_buffers.deinit(allocator);
    }
    var resolved_buffers: std.ArrayList([]const u8) = .empty;
    defer resolved_buffers.deinit(allocator);

    if (root.get("buffers")) |bufs_val| {
        for (bufs_val.array.items, 0..) |b_val, bi| {
            const b_obj = b_val.object;
            if (b_obj.get("uri")) |uri_val| {
                const uri = uri_val.string;
                if (std.mem.startsWith(u8, uri, "data:")) {
                    const decoded = try decodeBase64DataUri(allocator, uri);
                    errdefer allocator.free(decoded);
                    try owned_buffers.append(allocator, decoded);
                    try resolved_buffers.append(allocator, decoded);
                } else if (external_buffers) |exts| {
                    var found: ?[]const u8 = null;
                    for (exts) |ext| {
                        if (std.mem.eql(u8, ext.uri, uri)) {
                            found = ext.bytes;
                            break;
                        }
                    }
                    try resolved_buffers.append(allocator, found orelse return error.MissingExternalBuffer);
                } else {
                    return error.MissingExternalBuffer;
                }
            } else if (bi == 0 and chunks.bin_bytes != null) {
                try resolved_buffers.append(allocator, chunks.bin_bytes.?);
            } else {
                return error.MissingGltfBufferUri;
            }
        }
    } else if (chunks.bin_bytes) |bin| {
        try resolved_buffers.append(allocator, bin);
    }

    const empty_vals: []const std.json.Value = &.{};
    const buffer_views = if (root.get("bufferViews")) |bv| bv.array.items else empty_vals;
    const accessors = if (root.get("accessors")) |ac| ac.array.items else empty_vals;

    var scene = GltfScene{ .allocator = allocator };
    errdefer scene.deinit();

    // 2. Meshes & Primitives
    if (root.get("meshes")) |meshes_val| {
        const mesh_items = meshes_val.array.items;
        const meshes = try allocator.alloc(GltfMesh, mesh_items.len);
        @memset(meshes, GltfMesh{});
        scene.meshes = meshes;

        for (mesh_items, 0..) |m_val, mi| {
            const m_obj = m_val.object;
            meshes[mi].name = try optName(allocator, m_obj);
            const prim_items = (m_obj.get("primitives") orelse return error.InvalidGltf).array.items;
            const prims = try allocator.alloc(GltfPrimitive, prim_items.len);
            var prim_count: usize = 0;
            errdefer {
                for (prims[0..prim_count]) |*p| p.deinit(allocator);
                allocator.free(prims);
            }
            for (prim_items, 0..) |p_val, pi| {
                prims[pi] = try parsePrimitive(allocator, p_val.object, accessors, buffer_views, resolved_buffers.items);
                prim_count += 1;
            }
            meshes[mi].primitives = prims;
        }
    }

    // 3. Materials
    if (root.get("materials")) |mats_val| {
        const mat_items = mats_val.array.items;
        const materials = try allocator.alloc(GltfMaterial, mat_items.len);
        @memset(materials, GltfMaterial{});
        scene.materials = materials;

        for (mat_items, 0..) |m_val, mi| {
            const m_obj = m_val.object;
            var mat = GltfMaterial{
                .name = try optName(allocator, m_obj),
            };
            if (m_obj.get("pbrMetallicRoughness")) |pbr_val| {
                const pbr_obj = pbr_val.object;
                if (pbr_obj.get("baseColorFactor")) |bcf| {
                    for (0..4) |ci| mat.base_color_factor[ci] = try jsonAsF32(bcf.array.items[ci]);
                }
                if (pbr_obj.get("metallicFactor")) |mf| mat.metallic_factor = try jsonAsF32(mf);
                if (pbr_obj.get("roughnessFactor")) |rf| mat.roughness_factor = try jsonAsF32(rf);
                if (pbr_obj.get("baseColorTexture")) |bct| {
                    mat.base_color_tex = try jsonAsUsize(bct.object.get("index") orelse return error.InvalidGltf);
                }
                if (pbr_obj.get("metallicRoughnessTexture")) |mrt| {
                    mat.metallic_roughness_tex = try jsonAsUsize(mrt.object.get("index") orelse return error.InvalidGltf);
                }
            }
            if (m_obj.get("emissiveFactor")) |ef| {
                for (0..3) |ci| mat.emissive_factor[ci] = try jsonAsF32(ef.array.items[ci]);
            }
            if (m_obj.get("alphaMode")) |am| {
                if (std.mem.eql(u8, am.string, "MASK")) mat.alpha_mode = .mask else if (std.mem.eql(u8, am.string, "BLEND")) mat.alpha_mode = .blend else mat.alpha_mode = .opaque_;
            }
            if (m_obj.get("alphaCutoff")) |ac| mat.alpha_cutoff = try jsonAsF32(ac);
            if (m_obj.get("doubleSided")) |ds| mat.double_sided = ds.bool;
            if (m_obj.get("normalTexture")) |nt| {
                mat.normal_tex = try jsonAsUsize(nt.object.get("index") orelse return error.InvalidGltf);
            }
            if (m_obj.get("occlusionTexture")) |ot| {
                mat.occlusion_tex = try jsonAsUsize(ot.object.get("index") orelse return error.InvalidGltf);
            }
            if (m_obj.get("emissiveTexture")) |et| {
                mat.emissive_tex = try jsonAsUsize(et.object.get("index") orelse return error.InvalidGltf);
            }
            materials[mi] = mat;
        }
    }

    // 4. Images
    if (root.get("images")) |imgs_val| {
        const img_items = imgs_val.array.items;
        const images = try allocator.alloc(GltfImage, img_items.len);
        @memset(images, GltfImage{});
        scene.images = images;

        for (img_items, 0..) |i_val, ii| {
            const i_obj = i_val.object;
            var img = GltfImage{
                .name = try optName(allocator, i_obj),
            };
            errdefer img.deinit(allocator);
            if (i_obj.get("mimeType")) |mt| img.mime_type = try allocator.dupe(u8, mt.string);
            if (i_obj.get("uri")) |u| {
                img.uri = try allocator.dupe(u8, u.string);
                if (std.mem.startsWith(u8, u.string, "data:")) {
                    img.data = try decodeBase64DataUri(allocator, u.string);
                }
            }
            if (i_obj.get("bufferView")) |bv_val| {
                const bv_idx = try jsonAsUsize(bv_val);
                if (bv_idx >= buffer_views.len) return error.InvalidGltf;
                img.buffer_view = bv_idx;
                const bv = buffer_views[bv_idx].object;
                const buf_idx: usize = if (bv.get("buffer")) |b| try jsonAsUsize(b) else 0;
                if (buf_idx >= resolved_buffers.items.len) return error.InvalidGltf;
                const off: usize = if (bv.get("byteOffset")) |o| try jsonAsUsize(o) else 0;
                const len = try jsonAsUsize(bv.get("byteLength") orelse return error.InvalidGltf);
                const buf = resolved_buffers.items[buf_idx];
                if (off + len > buf.len) return error.InvalidGltf;
                img.data = try allocator.dupe(u8, buf[off .. off + len]);
            }
            images[ii] = img;
        }
    }

    // 5. Textures
    if (root.get("textures")) |texs_val| {
        const tex_items = texs_val.array.items;
        const textures = try allocator.alloc(GltfTexture, tex_items.len);
        @memset(textures, GltfTexture{});
        scene.textures = textures;

        for (tex_items, 0..) |t_val, ti| {
            const t_obj = t_val.object;
            textures[ti] = .{
                .name = try optName(allocator, t_obj),
                .source = if (t_obj.get("source")) |s| try jsonAsUsize(s) else null,
                .sampler = if (t_obj.get("sampler")) |s| try jsonAsUsize(s) else null,
            };
        }
    }

    // 6. Nodes
    if (root.get("nodes")) |nodes_val| {
        const node_items = nodes_val.array.items;
        const nodes = try allocator.alloc(GltfNode, node_items.len);
        @memset(nodes, GltfNode{});
        scene.nodes = nodes;

        for (node_items, 0..) |n_val, ni| {
            const n_obj = n_val.object;
            var node = GltfNode{
                .name = try optName(allocator, n_obj),
                .mesh = if (n_obj.get("mesh")) |m| try jsonAsUsize(m) else null,
                .skin = if (n_obj.get("skin")) |s| try jsonAsUsize(s) else null,
            };
            errdefer node.deinit(allocator);
            if (n_obj.get("children")) |ch_val| {
                const ch = try allocator.alloc(usize, ch_val.array.items.len);
                errdefer allocator.free(ch);
                for (ch_val.array.items, 0..) |c, ci| ch[ci] = try jsonAsUsize(c);
                node.children = ch;
            }
            if (n_obj.get("translation")) |t_val| {
                for (0..3) |k| node.translation[k] = try jsonAsF32(t_val.array.items[k]);
            }
            if (n_obj.get("rotation")) |r_val| {
                for (0..4) |k| node.rotation[k] = try jsonAsF32(r_val.array.items[k]);
            }
            if (n_obj.get("scale")) |s_val| {
                for (0..3) |k| node.scale[k] = try jsonAsF32(s_val.array.items[k]);
            }
            if (n_obj.get("matrix")) |m_val| {
                var mat: [16]f32 = undefined;
                for (0..16) |k| mat[k] = try jsonAsF32(m_val.array.items[k]);
                node.matrix = mat;
            }
            nodes[ni] = node;
        }
    }

    // 7. Scenes
    if (root.get("scene")) |ds| scene.default_scene = try jsonAsUsize(ds);
    if (root.get("scenes")) |scenes_val| {
        const scene_items = scenes_val.array.items;
        const scenes = try allocator.alloc(GltfSceneRoot, scene_items.len);
        @memset(scenes, GltfSceneRoot{});
        scene.scenes = scenes;

        for (scene_items, 0..) |s_val, si| {
            const s_obj = s_val.object;
            var sr = GltfSceneRoot{
                .name = try optName(allocator, s_obj),
            };
            errdefer sr.deinit(allocator);
            if (s_obj.get("nodes")) |n_val| {
                const nds = try allocator.alloc(usize, n_val.array.items.len);
                errdefer allocator.free(nds);
                for (n_val.array.items, 0..) |nv, ni| nds[ni] = try jsonAsUsize(nv);
                sr.nodes = nds;
            }
            scenes[si] = sr;
        }
    }

    // 8. Skins
    if (root.get("skins")) |skins_val| {
        const skin_items = skins_val.array.items;
        const skins = try allocator.alloc(GltfSkin, skin_items.len);
        @memset(skins, GltfSkin{});
        scene.skins = skins;

        for (skin_items, 0..) |sk_val, ski| {
            const sk_obj = sk_val.object;
            var skin = GltfSkin{
                .name = try optName(allocator, sk_obj),
                .skeleton_root = if (sk_obj.get("skeleton")) |s| try jsonAsUsize(s) else null,
            };
            errdefer skin.deinit(allocator);
            if (sk_obj.get("joints")) |j_val| {
                const jts = try allocator.alloc(usize, j_val.array.items.len);
                errdefer allocator.free(jts);
                for (j_val.array.items, 0..) |jv, ji| jts[ji] = try jsonAsUsize(jv);
                skin.joints = jts;
            }
            if (sk_obj.get("inverseBindMatrices")) |ibm_val| {
                const ibm_view = try resolveAccessorView(accessors, buffer_views, resolved_buffers.items, try jsonAsUsize(ibm_val));
                const mats = try allocator.alloc([16]f32, ibm_view.count);
                errdefer allocator.free(mats);
                for (0..ibm_view.count) |mi| {
                    const base = ibm_view.offset + mi * ibm_view.stride;
                    for (0..16) |k| {
                        mats[mi][k] = readF32(ibm_view.bytes, base + k * 4);
                    }
                }
                skin.inverse_bind_matrices = mats;
            }
            skins[ski] = skin;
        }
    }

    // 9. Animations
    if (root.get("animations")) |anims_val| {
        const anim_items = anims_val.array.items;
        const anims = try allocator.alloc(GltfAnimation, anim_items.len);
        @memset(anims, GltfAnimation{});
        scene.animations = anims;

        for (anim_items, 0..) |a_val, ai| {
            const a_obj = a_val.object;
            var anim = GltfAnimation{
                .name = try optName(allocator, a_obj),
            };
            errdefer anim.deinit(allocator);

            if (a_obj.get("samplers")) |s_val| {
                const s_items = s_val.array.items;
                const samplers = try allocator.alloc(GltfAnimationSampler, s_items.len);
                var s_done: usize = 0;
                errdefer {
                    for (samplers[0..s_done]) |*sp| sp.deinit(allocator);
                    allocator.free(samplers);
                }
                for (s_items, 0..) |sp_val, si| {
                    const sp_obj = sp_val.object;
                    const in_view = try resolveAccessorView(accessors, buffer_views, resolved_buffers.items, try jsonAsUsize(sp_obj.get("input") orelse return error.InvalidGltf));
                    const out_view = try resolveAccessorView(accessors, buffer_views, resolved_buffers.items, try jsonAsUsize(sp_obj.get("output") orelse return error.InvalidGltf));
                    const out_comps = try componentCountForType(out_view.type_str);

                    const times = try allocator.alloc(f32, in_view.count);
                    errdefer allocator.free(times);
                    for (0..in_view.count) |ti| {
                        times[ti] = readF32(in_view.bytes, in_view.offset + ti * in_view.stride);
                    }

                    const vals = try allocator.alloc(f32, out_view.count * out_comps);
                    errdefer allocator.free(vals);
                    const csz = try componentByteSize(out_view.component_type);
                    for (0..out_view.count) |oi| {
                        const base = out_view.offset + oi * out_view.stride;
                        for (0..out_comps) |ci| {
                            vals[oi * out_comps + ci] = try readNormalizedComponentF32(out_view.bytes, base + ci * csz, out_view.component_type);
                        }
                    }

                    var interp: GltfAnimationInterpolation = .linear;
                    if (sp_obj.get("interpolation")) |iv| {
                        if (std.mem.eql(u8, iv.string, "STEP")) interp = .step else if (std.mem.eql(u8, iv.string, "CUBICSPLINE")) interp = .cubicspline;
                    }
                    samplers[si] = .{
                        .input_times = times,
                        .output_values = vals,
                        .interpolation = interp,
                    };
                    s_done += 1;
                }
                anim.samplers = samplers;
            }

            if (a_obj.get("channels")) |c_val| {
                const c_items = c_val.array.items;
                const channels = try allocator.alloc(GltfAnimationChannel, c_items.len);
                errdefer allocator.free(channels);
                for (c_items, 0..) |ch_val, ci| {
                    const ch_obj = ch_val.object;
                    const sampler_idx = try jsonAsUsize(ch_obj.get("sampler") orelse return error.InvalidGltf);
                    const target_obj = (ch_obj.get("target") orelse return error.InvalidGltf).object;
                    const target_node: ?usize = if (target_obj.get("node")) |nv| try jsonAsUsize(nv) else null;
                    const path_str = (target_obj.get("path") orelse return error.InvalidGltf).string;
                    const path: GltfAnimationPath = if (std.mem.eql(u8, path_str, "translation"))
                        .translation
                    else if (std.mem.eql(u8, path_str, "rotation"))
                        .rotation
                    else if (std.mem.eql(u8, path_str, "scale"))
                        .scale
                    else if (std.mem.eql(u8, path_str, "weights"))
                        .weights
                    else
                        return error.InvalidGltf;

                    channels[ci] = .{
                        .sampler_index = sampler_idx,
                        .target_node = target_node,
                        .path = path,
                    };
                }
                anim.channels = channels;
            }

            anims[ai] = anim;
        }
    }

    return scene;
}

/// Loads the first mesh primitive from a glTF 2.0 JSON document.
/// If `external_bin` is null, buffer 0 must be an embedded `;base64,` data URI.
pub fn loadGltfFromMemory(
    allocator: std.mem.Allocator,
    gltf_json: []const u8,
    external_bin: ?[]const u8,
) !MeshData {
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, gltf_json, .{});
    defer parsed.deinit();

    const root = parsed.value.object;
    const buffers_arr = (root.get("buffers") orelse return error.InvalidGltf).array;
    if (buffers_arr.items.len == 0) return error.InvalidGltf;

    var owned_bin: ?[]u8 = null;
    defer if (owned_bin) |b| allocator.free(b);

    const bin_bytes: []const u8 = if (external_bin) |ext|
        ext
    else blk: {
        const buf_obj = buffers_arr.items[0].object;
        const uri_val = buf_obj.get("uri") orelse return error.MissingGltfBufferUri;
        owned_bin = try decodeBase64DataUri(allocator, uri_val.string);
        break :blk owned_bin.?;
    };

    const buffer_views = (root.get("bufferViews") orelse return error.InvalidGltf).array;
    const accessors = (root.get("accessors") orelse return error.InvalidGltf).array;
    const meshes = (root.get("meshes") orelse return error.InvalidGltf).array;
    if (meshes.items.len == 0) return error.InvalidGltf;

    const primitives = (meshes.items[0].object.get("primitives") orelse return error.InvalidGltf).array;
    if (primitives.items.len == 0) return error.InvalidGltf;
    const prim = primitives.items[0].object;
    const attrs = (prim.get("attributes") orelse return error.InvalidGltf).object;

    const pos_acc_idx: usize = @intCast((attrs.get("POSITION") orelse return error.MissingPositionAttribute).integer);
    const pos_acc = accessors.items[pos_acc_idx].object;
    const vert_count: usize = @intCast(pos_acc.get("count").?.integer);
    const pos_bv = buffer_views.items[@intCast(pos_acc.get("bufferView").?.integer)].object;
    const pos_off: usize = @intCast((pos_bv.get("byteOffset") orelse std.json.Value{ .integer = 0 }).integer +
        (pos_acc.get("byteOffset") orelse std.json.Value{ .integer = 0 }).integer);
    const pos_stride: usize = if (pos_bv.get("byteStride")) |s| @intCast(s.integer) else 12;

    const norm_acc_opt: ?std.json.ObjectMap = if (attrs.get("NORMAL")) |nv| accessors.items[@intCast(nv.integer)].object else null;
    const uv_acc_opt: ?std.json.ObjectMap = if (attrs.get("TEXCOORD_0")) |tv| accessors.items[@intCast(tv.integer)].object else null;

    const vertices = try allocator.alloc(Vertex3D, vert_count);
    errdefer allocator.free(vertices);

    for (0..vert_count) |vi| {
        const p_base = pos_off + vi * pos_stride;
        var v = Vertex3D{
            .x = readF32(bin_bytes, p_base + 0),
            .y = readF32(bin_bytes, p_base + 4),
            .z = readF32(bin_bytes, p_base + 8),
            .nx = 0,
            .ny = 1,
            .nz = 0,
            .u = 0,
            .v = 0,
        };
        if (norm_acc_opt) |na| {
            const bv = buffer_views.items[@intCast(na.get("bufferView").?.integer)].object;
            const off: usize = @intCast((bv.get("byteOffset") orelse std.json.Value{ .integer = 0 }).integer +
                (na.get("byteOffset") orelse std.json.Value{ .integer = 0 }).integer);
            const stride: usize = if (bv.get("byteStride")) |s| @intCast(s.integer) else 12;
            const base = off + vi * stride;
            v.nx = readF32(bin_bytes, base + 0);
            v.ny = readF32(bin_bytes, base + 4);
            v.nz = readF32(bin_bytes, base + 8);
        }
        if (uv_acc_opt) |ta| {
            const bv = buffer_views.items[@intCast(ta.get("bufferView").?.integer)].object;
            const off: usize = @intCast((bv.get("byteOffset") orelse std.json.Value{ .integer = 0 }).integer +
                (ta.get("byteOffset") orelse std.json.Value{ .integer = 0 }).integer);
            const stride: usize = if (bv.get("byteStride")) |s| @intCast(s.integer) else 8;
            const base = off + vi * stride;
            v.u = readF32(bin_bytes, base + 0);
            v.v = readF32(bin_bytes, base + 4);
        }
        vertices[vi] = v;
    }

    var indices: []u32 = undefined;
    if (prim.get("indices")) |idx_val| {
        const idx_acc = accessors.items[@intCast(idx_val.integer)].object;
        const idx_count: usize = @intCast(idx_acc.get("count").?.integer);
        const comp_type: i64 = idx_acc.get("componentType").?.integer;
        const idx_bv = buffer_views.items[@intCast(idx_acc.get("bufferView").?.integer)].object;
        const idx_off: usize = @intCast((idx_bv.get("byteOffset") orelse std.json.Value{ .integer = 0 }).integer +
            (idx_acc.get("byteOffset") orelse std.json.Value{ .integer = 0 }).integer);

        indices = try allocator.alloc(u32, idx_count);
        for (0..idx_count) |ii| {
            indices[ii] = switch (comp_type) {
                5123 => std.mem.readInt(u16, bin_bytes[idx_off + ii * 2 ..][0..2], .little),
                5125 => std.mem.readInt(u32, bin_bytes[idx_off + ii * 4 ..][0..4], .little),
                5121 => bin_bytes[idx_off + ii],
                else => return error.UnsupportedIndexType,
            };
        }
    } else {
        indices = try allocator.alloc(u32, vert_count);
        for (0..vert_count) |ii| indices[ii] = @intCast(ii);
    }

    const bounds = computeBounds(vertices);
    return .{
        .allocator = allocator,
        .vertices = vertices,
        .indices = indices,
        .bounds_center = bounds.center,
        .bounds_radius = bounds.radius,
    };
}

/// Generates a unit cube mesh centered at the origin with half-extent `h`.
pub fn createCubeMesh(allocator: std.mem.Allocator, h: f32) !MeshData {
    const verts = try allocator.dupe(Vertex3D, &.{
        // Front (+Z)
        .{ .x = -h, .y = -h, .z = h, .nx = 0, .ny = 0, .nz = 1, .u = 0, .v = 1 },
        .{ .x = h, .y = -h, .z = h, .nx = 0, .ny = 0, .nz = 1, .u = 1, .v = 1 },
        .{ .x = h, .y = h, .z = h, .nx = 0, .ny = 0, .nz = 1, .u = 1, .v = 0 },
        .{ .x = -h, .y = h, .z = h, .nx = 0, .ny = 0, .nz = 1, .u = 0, .v = 0 },
        // Back (-Z)
        .{ .x = h, .y = -h, .z = -h, .nx = 0, .ny = 0, .nz = -1, .u = 0, .v = 1 },
        .{ .x = -h, .y = -h, .z = -h, .nx = 0, .ny = 0, .nz = -1, .u = 1, .v = 1 },
        .{ .x = -h, .y = h, .z = -h, .nx = 0, .ny = 0, .nz = -1, .u = 1, .v = 0 },
        .{ .x = h, .y = h, .z = -h, .nx = 0, .ny = 0, .nz = -1, .u = 0, .v = 0 },
        // Top (+Y)
        .{ .x = -h, .y = h, .z = h, .nx = 0, .ny = 1, .nz = 0, .u = 0, .v = 1 },
        .{ .x = h, .y = h, .z = h, .nx = 0, .ny = 1, .nz = 0, .u = 1, .v = 1 },
        .{ .x = h, .y = h, .z = -h, .nx = 0, .ny = 1, .nz = 0, .u = 1, .v = 0 },
        .{ .x = -h, .y = h, .z = -h, .nx = 0, .ny = 1, .nz = 0, .u = 0, .v = 0 },
        // Bottom (-Y)
        .{ .x = -h, .y = -h, .z = -h, .nx = 0, .ny = -1, .nz = 0, .u = 0, .v = 1 },
        .{ .x = h, .y = -h, .z = -h, .nx = 0, .ny = -1, .nz = 0, .u = 1, .v = 1 },
        .{ .x = h, .y = -h, .z = h, .nx = 0, .ny = -1, .nz = 0, .u = 1, .v = 0 },
        .{ .x = -h, .y = -h, .z = h, .nx = 0, .ny = -1, .nz = 0, .u = 0, .v = 0 },
        // Right (+X)
        .{ .x = h, .y = -h, .z = h, .nx = 1, .ny = 0, .nz = 0, .u = 0, .v = 1 },
        .{ .x = h, .y = -h, .z = -h, .nx = 1, .ny = 0, .nz = 0, .u = 1, .v = 1 },
        .{ .x = h, .y = h, .z = -h, .nx = 1, .ny = 0, .nz = 0, .u = 1, .v = 0 },
        .{ .x = h, .y = h, .z = h, .nx = 1, .ny = 0, .nz = 0, .u = 0, .v = 0 },
        // Left (-X)
        .{ .x = -h, .y = -h, .z = -h, .nx = -1, .ny = 0, .nz = 0, .u = 0, .v = 1 },
        .{ .x = -h, .y = -h, .z = h, .nx = -1, .ny = 0, .nz = 0, .u = 1, .v = 1 },
        .{ .x = -h, .y = h, .z = h, .nx = -1, .ny = 0, .nz = 0, .u = 1, .v = 0 },
        .{ .x = -h, .y = h, .z = -h, .nx = -1, .ny = 0, .nz = 0, .u = 0, .v = 0 },
    });
    errdefer allocator.free(verts);

    const inds = try allocator.dupe(u32, &.{
        0,  1,  2,  0,  2,  3,
        4,  5,  6,  4,  6,  7,
        8,  9,  10, 8,  10, 11,
        12, 13, 14, 12, 14, 15,
        16, 17, 18, 16, 18, 19,
        20, 21, 22, 20, 22, 23,
    });
    const bounds = computeBounds(verts);
    return .{
        .allocator = allocator,
        .vertices = verts,
        .indices = inds,
        .bounds_center = bounds.center,
        .bounds_radius = bounds.radius,
    };
}
