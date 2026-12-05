//! Public shader and material contracts for renderer extensions.

const std = @import("std");

/// Typed shader asset handle whose storage is managed by an asset source.
pub const ShaderHandle = struct {
    id: u64,
    revision: u32 = 1,
};

/// Stage and entry points used to build a render pipeline.
pub const ShaderStages = struct {
    vertex: ShaderHandle,
    fragment: ShaderHandle,
    vertex_entry: []const u8 = "vs_main",
    fragment_entry: []const u8 = "fs_main",
};

/// GPU resource kind declared by a material binding.
pub const BindingKind = enum { uniform_buffer, sampled_texture, sampler, read_only_storage_buffer };

/// Explicit shader binding metadata; binding numbers must be unique per group.
pub const BindingDesc = struct {
    group: u32,
    binding: u32,
    kind: BindingKind,
    min_size: u64 = 0,
    visibility: ShaderVisibility = .{ .vertex = true, .fragment = true },
};

/// Shader stages allowed to access a declared resource.
pub const ShaderVisibility = packed struct { vertex: bool = false, fragment: bool = false, compute: bool = false };

/// Raster and depth choices that contribute to pipeline specialization.
pub const PipelineState = struct {
    phase: RenderPhase = .opaque_,
    blend: BlendMode = .none,
    cull: CullMode = .back,
    depth_write: bool = true,
    casts_shadows: bool = true,
    bounds_expansion: f32 = 0.0,
};

/// Canonical alias for `PipelineState`.
pub const MaterialPipelineState = PipelineState;

/// Scalar/vector/matrix kinds supported by explicit GPU uniform layouts.
pub const UniformFieldKind = enum {
    f32,
    vec2f,
    vec3f,
    vec4f,
    u32,
    i32,
    mat4f,

    /// GPU byte size of this kind.
    pub fn byteSize(self: UniformFieldKind) u32 {
        return switch (self) {
            .f32, .u32, .i32 => 4,
            .vec2f => 8,
            .vec3f => 12,
            .vec4f => 16,
            .mat4f => 64,
        };
    }

    /// Required WGSL alignment in bytes.
    pub fn requiredAlignment(self: UniformFieldKind) u32 {
        return switch (self) {
            .f32, .u32, .i32 => 4,
            .vec2f => 8,
            .vec3f, .vec4f, .mat4f => 16,
        };
    }
};

/// Explicit field mapping from a Zig struct field name to a GPU uniform byte offset.
pub const UniformFieldDesc = struct {
    field_name: []const u8,
    offset: u32,
    kind: UniformFieldKind,
};

/// Explicit GPU uniform buffer layout validated before pipeline creation.
pub const UniformLayoutDesc = struct {
    total_size: u32,
    fields: []const UniformFieldDesc,
};

/// Combined binding and uniform layout contract for a material type.
pub const MaterialBindings = struct {
    bindings: []const BindingDesc = &.{},
    uniform_layout: ?UniformLayoutDesc = null,
};

/// Device limits checked when validating a `MaterialDescriptor`.
pub const DeviceLimits = struct {
    max_bind_groups: u32 = 4,
    max_bindings_per_group: u32 = 16,
    max_uniform_buffer_size: u64 = 65536,
    min_uniform_offset_alignment: u32 = 256,
};

/// Extension descriptor for `ExtendedMaterial(StandardMaterial, Extension)`.
pub const MaterialExtensionDescriptor = struct {
    name: []const u8,
    vertex_shader: ?ShaderHandle = null,
    fragment_shader: ?ShaderHandle = null,
    feature_flags: []const []const u8 = &.{},
    bindings: []const BindingDesc = &.{},
    uniform_layout: ?UniformLayoutDesc = null,
    pipeline_override: ?MaterialPipelineState = null,
    bounds_expansion: f32 = 0.0,
};

/// Combines `StandardMaterial` (or a type marked `is_standard_material`) with `Extension`.
/// Rejects any other base type at compile time.
pub fn ExtendedMaterial(comptime Base: type, comptime Extension: type) type {
    const is_std = @hasDecl(Base, "is_standard_material") and Base.is_standard_material;
    if (!is_std) {
        @compileError("ExtendedMaterial only supports StandardMaterial as Base");
    }
    return struct {
        pub const BaseType = Base;
        pub const ExtensionType = Extension;
        pub const is_extended_material = true;

        base: Base = .{},
        extension: Extension = .{},
    };
}

/// Validates explicit uniform layout offsets, sizes, alignment, and non-overlap.
pub fn validateUniformLayout(layout: UniformLayoutDesc) !void {
    if (layout.total_size == 0 or (layout.total_size % 16) != 0) {
        return error.InvalidUniformLayoutAlignment;
    }
    for (layout.fields, 0..) |f, i| {
        const sz = f.kind.byteSize();
        const align_req = f.kind.requiredAlignment();
        if ((f.offset % align_req) != 0) return error.InvalidUniformFieldAlignment;
        if (@as(u64, f.offset) + @as(u64, sz) > layout.total_size) return error.UniformFieldOutOfBounds;
        for (layout.fields[0..i]) |prev| {
            const prev_end = prev.offset + prev.kind.byteSize();
            const cur_end = f.offset + sz;
            if (f.offset < prev_end and prev.offset < cur_end) return error.OverlappingUniformFields;
        }
    }
}

/// Packs fields of `value` into `out_buf` according to `layout` (never raw struct memcpy).
pub fn packUniformBytes(comptime T: type, value: T, layout: UniformLayoutDesc, out_buf: []u8) !void {
    if (out_buf.len < layout.total_size) return error.UniformBufferTooSmall;
    @memset(out_buf[0..layout.total_size], 0);
    inline for (@typeInfo(T).@"struct".field_names) |fname| {
        const v = @field(value, fname);
        const FieldT = @TypeOf(v);
        for (layout.fields) |df| {
            if (std.mem.eql(u8, fname, df.field_name)) {
                const dst = out_buf[df.offset..][0..df.kind.byteSize()];
                if (FieldT == f32) {
                    if (df.kind != .f32) return error.UniformFieldTypeMismatch;
                    @memcpy(dst, std.mem.asBytes(&v));
                } else if (FieldT == u32) {
                    if (df.kind != .u32) return error.UniformFieldTypeMismatch;
                    @memcpy(dst, std.mem.asBytes(&v));
                } else if (FieldT == i32) {
                    if (df.kind != .i32) return error.UniformFieldTypeMismatch;
                    @memcpy(dst, std.mem.asBytes(&v));
                } else if (FieldT == [2]f32) {
                    if (df.kind != .vec2f) return error.UniformFieldTypeMismatch;
                    @memcpy(dst, std.mem.sliceAsBytes(&v));
                } else if (FieldT == [3]f32) {
                    if (df.kind != .vec3f) return error.UniformFieldTypeMismatch;
                    @memcpy(dst, std.mem.sliceAsBytes(&v));
                } else if (FieldT == [4]f32) {
                    if (df.kind != .vec4f) return error.UniformFieldTypeMismatch;
                    @memcpy(dst, std.mem.sliceAsBytes(&v));
                } else if (FieldT == [16]f32) {
                    if (df.kind != .mat4f) return error.UniformFieldTypeMismatch;
                    @memcpy(dst, std.mem.sliceAsBytes(&v));
                } else {
                    return error.UnsupportedUniformFieldType;
                }
            }
        }
    }
}

/// Render phase in which a material is submitted.
pub const RenderPhase = enum { opaque_, masked, transparent };
/// Supported color blending policies.
pub const BlendMode = enum { none, alpha, additive, multiply };
/// Face culling policy.
pub const CullMode = enum { none, front, back };

/// Declarative shader, binding, and pipeline contract for a material type.
pub const MaterialDescriptor = struct {
    name: []const u8,
    shaders: ShaderStages,
    /// Optional composed WGSL source strings (linked from WESL) for GPU pipeline compilation.
    compiled_vs_wgsl: ?[]const u8 = null,
    compiled_fs_wgsl: ?[]const u8 = null,
    bindings: []const BindingDesc = &.{},
    uniform_layout: ?UniformLayoutDesc = null,
    feature_flags: []const []const u8 = &.{},
    pipeline: PipelineState = .{},
};

/// Validates `mat_desc` against explicit GPU `limits`, binding uniqueness, and uniform layout.
pub fn validateDescriptor(mat_desc: MaterialDescriptor, limits: DeviceLimits) !void {
    if (mat_desc.name.len == 0 or mat_desc.shaders.vertex.id == 0 or mat_desc.shaders.fragment.id == 0) {
        return error.InvalidMaterialDescriptor;
    }
    try validateBindGroupReservation(mat_desc.bindings);
    for (mat_desc.bindings, 0..) |binding, i| {
        if (binding.group >= limits.max_bind_groups) return error.BindGroupOutOfRange;
        if (binding.binding >= limits.max_bindings_per_group) return error.BindingIndexOutOfRange;
        for (mat_desc.bindings[0..i]) |previous| {
            if (binding.group == previous.group and binding.binding == previous.binding) {
                return error.DuplicateMaterialBinding;
            }
        }
        if (binding.kind == .uniform_buffer) {
            if (binding.min_size == 0) return error.InvalidUniformBindingSize;
            if (binding.min_size > limits.max_uniform_buffer_size) return error.UniformBufferExceedsLimit;
        }
    }
    if (mat_desc.uniform_layout) |ul| {
        if (ul.total_size > limits.max_uniform_buffer_size) return error.UniformBufferExceedsLimit;
        try validateUniformLayout(ul);
    }
}

/// Rejects collisions with internal engine bindings across the 4 bind groups.
/// Group 0 reserves PBR material texture/sampler slots (0, 1, 2, 8, 9, 32..41).
/// Group 1 reserves draw vertex uniforms (0, 1); Group 2 reserves frame uniforms (0);
/// Group 3 reserves draw fragment uniforms (0).
pub fn validateBindGroupReservation(bindings: []const BindingDesc) !void {
    for (bindings) |b| {
        switch (b.group) {
            0 => {
                const reserved_g0 = b.binding == 0 or b.binding == 1 or b.binding == 2 or
                    b.binding == 8 or b.binding == 9 or (b.binding >= 32 and b.binding <= 41);
                if (reserved_g0) return error.ReservedMaterialBindingCollision;
            },
            1 => if (b.binding <= 1) return error.ReservedMaterialBindingCollision,
            2 => if (b.binding == 0) return error.ReservedMaterialBindingCollision,
            3 => if (b.binding == 0) return error.ReservedMaterialBindingCollision,
            else => return error.BindGroupOutOfRange,
        }
    }
}

/// Pipeline specialization key separating compiled pipeline identity from instance uniform updates.
pub const MaterialSpecializationKey = struct {
    vertex_shader_id: u64,
    vertex_revision: u32,
    fragment_shader_id: u64,
    fragment_revision: u32,
    feature_hash: u64,
    vertex_layout_hash: u64,
    sample_count: u32 = 1,
    pipeline: MaterialPipelineState,

    pub fn fromDescriptor(
        mat_desc: MaterialDescriptor,
        extra_features: []const []const u8,
        vertex_layout_hash: u64,
        sample_count: u32,
    ) MaterialSpecializationKey {
        var h = std.hash.Wyhash.init(0x53504543);
        for (mat_desc.feature_flags) |f| {
            h.update(f);
            h.update(&.{0});
        }
        for (extra_features) |f| {
            h.update(f);
            h.update(&.{1});
        }
        h.update(mat_desc.shaders.vertex_entry);
        h.update(&.{2});
        h.update(mat_desc.shaders.fragment_entry);
        return .{
            .vertex_shader_id = mat_desc.shaders.vertex.id,
            .vertex_revision = mat_desc.shaders.vertex.revision,
            .fragment_shader_id = mat_desc.shaders.fragment.id,
            .fragment_revision = mat_desc.shaders.fragment.revision,
            .feature_hash = h.final(),
            .vertex_layout_hash = vertex_layout_hash,
            .sample_count = sample_count,
            .pipeline = mat_desc.pipeline,
        };
    }

    pub fn hash(self: MaterialSpecializationKey) u64 {
        var h = std.hash.Wyhash.init(0x50495045);
        h.update(std.mem.asBytes(&self.vertex_shader_id));
        h.update(std.mem.asBytes(&self.vertex_revision));
        h.update(std.mem.asBytes(&self.fragment_shader_id));
        h.update(std.mem.asBytes(&self.fragment_revision));
        h.update(std.mem.asBytes(&self.feature_hash));
        h.update(std.mem.asBytes(&self.vertex_layout_hash));
        h.update(std.mem.asBytes(&self.sample_count));
        h.update(std.mem.asBytes(&@intFromEnum(self.pipeline.phase)));
        h.update(std.mem.asBytes(&@intFromEnum(self.pipeline.blend)));
        h.update(std.mem.asBytes(&@intFromEnum(self.pipeline.cull)));
        h.update(std.mem.asBytes(&self.pipeline.depth_write));
        h.update(std.mem.asBytes(&self.pipeline.casts_shadows));
        return h.final();
    }
};

/// A typed generational handle into `MaterialRegistry`.
pub fn Handle(comptime T: type) type {
    return struct {
        index: u32,
        generation: u32,
        pub const Material = T;
    };
}

const TypeVTable = struct {
    name: []const u8,
    descriptor: MaterialDescriptor,
    type_id: u64,
};

const Slot = struct {
    generation: u32 = 1,
    type_id: u64 = 0,
    value: ?*anyopaque = null,
    destroy: ?*const fn (std.mem.Allocator, *anyopaque) void = null,
};

/// Owns typed material values and shader descriptors for the lifetime of a renderer.
pub const MaterialRegistry = struct {
    allocator: std.mem.Allocator,
    types: std.ArrayList(TypeVTable) = .empty,
    slots: std.ArrayList(Slot) = .empty,

    /// Creates an empty registry.
    pub fn init(allocator: std.mem.Allocator) MaterialRegistry { return .{ .allocator = allocator }; }

    /// Frees registered values and registry storage.
    pub fn deinit(self: *MaterialRegistry) void {
        for (self.slots.items) |slot| if (slot.value) |value| slot.destroy.?(self.allocator, value);
        self.slots.deinit(self.allocator);
        self.types.deinit(self.allocator);
    }

    /// Registers a material type and its explicit GPU contract.
    pub fn registerType(self: *MaterialRegistry, comptime T: type, mat_desc: MaterialDescriptor) !void {
        return self.register(T, mat_desc);
    }

    /// Registers a material type and its explicit GPU contract.
    pub fn register(self: *MaterialRegistry, comptime T: type, mat_desc: MaterialDescriptor) !void {
        try validateDescriptor(mat_desc, .{});
        const id = typeId(T);
        for (self.types.items) |known| {
            if (known.type_id == id) return error.MaterialTypeAlreadyRegistered;
            if (std.mem.eql(u8, known.name, mat_desc.name)) return error.DuplicateMaterialTypeName;
        }
        try self.types.append(self.allocator, .{ .name = mat_desc.name, .descriptor = mat_desc, .type_id = id });
    }

    /// Adds a value of a previously registered material type.
    pub fn add(self: *MaterialRegistry, comptime T: type, value: T) !Handle(T) {
        const id = typeId(T);
        if (!self.isRegistered(id)) return error.UnregisteredMaterialType;
        const owned = try self.allocator.create(T);
        errdefer self.allocator.destroy(owned);
        owned.* = value;
        for (self.slots.items, 0..) |*slot, i| {
            if (slot.value == null) {
                slot.type_id = id;
                slot.value = owned;
                slot.destroy = destroyValue(T);
                return .{ .index = @intCast(i), .generation = slot.generation };
            }
        }
        const index: u32 = @intCast(self.slots.items.len);
        try self.slots.append(self.allocator, .{ .type_id = id, .value = owned, .destroy = destroyValue(T) });
        return .{ .index = index, .generation = 1 };
    }

    /// Returns a typed pointer if the handle is live and matches `T`.
    pub fn get(self: *const MaterialRegistry, comptime T: type, handle: Handle(T)) ?*const T {
        if (handle.index >= self.slots.items.len) return null;
        const slot = &self.slots.items[handle.index];
        if (slot.generation != handle.generation or slot.type_id != typeId(T)) return null;
        return @ptrCast(@alignCast(slot.value orelse return null));
    }

    /// Replaces a live typed value while retaining its handle.
    pub fn update(self: *MaterialRegistry, comptime T: type, handle: Handle(T), value: T) bool {
        if (handle.index >= self.slots.items.len) return false;
        const slot = &self.slots.items[handle.index];
        if (slot.generation != handle.generation or slot.type_id != typeId(T) or slot.value == null) return false;
        @as(*T, @ptrCast(@alignCast(slot.value.?))).* = value;
        return true;
    }

    /// Removes a material and invalidates its handle.
    pub fn remove(self: *MaterialRegistry, comptime T: type, handle: Handle(T)) bool {
        if (handle.index >= self.slots.items.len) return false;
        const slot = &self.slots.items[handle.index];
        if (slot.generation != handle.generation or slot.type_id != typeId(T) or slot.value == null) return false;
        slot.destroy.?(self.allocator, slot.value.?);
        slot.value = null;
        slot.destroy = null;
        slot.type_id = 0;
        slot.generation +%= 1;
        if (slot.generation == 0) slot.generation = 1;
        return true;
    }

    /// Type-erased removal by `(type_id, index, generation)`.
    pub fn removeById(self: *MaterialRegistry, type_id: u64, index: u32, generation: u32) bool {
        if (index >= self.slots.items.len) return false;
        const slot = &self.slots.items[index];
        if (slot.generation != generation or slot.type_id != type_id or slot.value == null) return false;
        slot.destroy.?(self.allocator, slot.value.?);
        slot.value = null;
        slot.destroy = null;
        slot.type_id = 0;
        slot.generation +%= 1;
        if (slot.generation == 0) slot.generation = 1;
        return true;
    }

    /// Looks up a registered material descriptor by Zig type.
    pub fn descriptor(self: *const MaterialRegistry, comptime T: type) ?MaterialDescriptor {
        for (self.types.items) |known| if (known.type_id == typeId(T)) return known.descriptor;
        return null;
    }

    /// Unregisters a previously registered material type.
    /// Rejects removal (`false`) while any live instances of `T` still exist.
    pub fn unregisterType(self: *MaterialRegistry, comptime T: type) bool {
        const id = typeId(T);
        for (self.slots.items) |slot| {
            if (slot.type_id == id and slot.value != null) return false;
        }
        for (self.types.items, 0..) |known, i| {
            if (known.type_id == id) {
                _ = self.types.swapRemove(i);
                return true;
            }
        }
        return false;
    }

    fn isRegistered(self: *const MaterialRegistry, id: u64) bool {
        for (self.types.items) |known| if (known.type_id == id) return true;
        return false;
    }
};

fn typeId(comptime T: type) u64 { return std.hash.Wyhash.hash(0x4D4154455249414C, @typeName(T)); }
fn destroyValue(comptime T: type) *const fn (std.mem.Allocator, *anyopaque) void {
    return struct {
        fn destroy(allocator: std.mem.Allocator, value: *anyopaque) void {
            allocator.destroy(@as(*T, @ptrCast(@alignCast(value))));
        }
    }.destroy;
}

test "typed material registry validates contracts and rejects stale handles" {
    const TestMaterial = struct { strength: f32 };
    var registry = MaterialRegistry.init(std.testing.allocator);
    defer registry.deinit();
    const desc = MaterialDescriptor{ .name = "test", .shaders = .{ .vertex = .{ .id = 1 }, .fragment = .{ .id = 2 } } };
    try registry.register(TestMaterial, desc);
    const handle = try registry.add(TestMaterial, .{ .strength = 0.5 });
    try std.testing.expectEqual(@as(f32, 0.5), registry.get(TestMaterial, handle).?.strength);
    try std.testing.expect(registry.update(TestMaterial, handle, .{ .strength = 1.0 }));
    try std.testing.expectEqual(@as(f32, 1.0), registry.get(TestMaterial, handle).?.strength);
    try std.testing.expect(registry.remove(TestMaterial, handle));
    try std.testing.expect(registry.get(TestMaterial, handle) == null);
}

test "material descriptor rejects duplicate bindings" {
    const TestMaterial = struct { value: f32 };
    var registry = MaterialRegistry.init(std.testing.allocator);
    defer registry.deinit();
    const bindings = [_]BindingDesc{ .{ .group = 1, .binding = 2, .kind = .uniform_buffer, .min_size = 16 }, .{ .group = 1, .binding = 2, .kind = .sampler } };
    try std.testing.expectError(error.DuplicateMaterialBinding, registry.register(TestMaterial, .{ .name = "bad", .shaders = .{ .vertex = .{ .id = 1 }, .fragment = .{ .id = 2 } }, .bindings = &bindings }));
}

test "uniform layout validation and explicit field packing" {
    const Custom = struct {
        color: [4]f32,
        threshold: f32,
    };
    const good_layout = UniformLayoutDesc{
        .total_size = 32,
        .fields = &.{
            .{ .field_name = "color", .offset = 0, .kind = .vec4f },
            .{ .field_name = "threshold", .offset = 16, .kind = .f32 },
        },
    };
    try validateUniformLayout(good_layout);
    var buf: [32]u8 = undefined;
    try packUniformBytes(Custom, .{ .color = .{ 1, 0.5, 0.25, 1 }, .threshold = 0.75 }, good_layout, &buf);
    const out_f = std.mem.bytesAsSlice(f32, &buf);
    try std.testing.expectEqual(@as(f32, 1.0), out_f[0]);
    try std.testing.expectEqual(@as(f32, 0.75), out_f[4]);

    // Reject unaligned vec4f at offset 4.
    const bad_align = UniformLayoutDesc{
        .total_size = 32,
        .fields = &.{.{ .field_name = "color", .offset = 4, .kind = .vec4f }},
    };
    try std.testing.expectError(error.InvalidUniformFieldAlignment, validateUniformLayout(bad_align));

    // Reject overlapping fields.
    const overlap = UniformLayoutDesc{
        .total_size = 32,
        .fields = &.{
            .{ .field_name = "color", .offset = 0, .kind = .vec4f },
            .{ .field_name = "threshold", .offset = 8, .kind = .f32 },
        },
    };
    try std.testing.expectError(error.OverlappingUniformFields, validateUniformLayout(overlap));
}

test "ExtendedMaterial combines StandardMaterial with custom extension" {
    const FakeStd = struct {
        pub const is_standard_material = true;
        roughness: f32 = 0.5,
    };
    const DissolveExt = struct { cutoff: f32 = 0.3 };
    const DissolveMat = ExtendedMaterial(FakeStd, DissolveExt);
    const m = DissolveMat{ .base = .{ .roughness = 0.8 }, .extension = .{ .cutoff = 0.6 } };
    try std.testing.expectEqual(@as(f32, 0.8), m.base.roughness);
    try std.testing.expectEqual(@as(f32, 0.6), m.extension.cutoff);
}
