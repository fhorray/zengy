//! UI surface handles, modes, generational surface registry, and planar UV mapping.

const std = @import("std");

/// Generational handle identifying a UI surface in `UiSurfaceRegistry`.
pub const UiSurfaceId = packed struct(u64) {
    /// Slot index in the surface registry.
    index: u32,
    /// Generational counter for ABA-safe handle validation.
    generation: u32,
};

/// Rendering and coordinate space mode for a UI surface.
pub const UiSurfaceMode = enum {
    /// Full-screen 2D overlay surface.
    screen,
    /// Surface bound to a specific camera viewport.
    camera_viewport,
    /// Offscreen render-target surface.
    offscreen,
    /// Planar 3D world-space surface.
    world_planar,
};

/// Retained descriptor and runtime state for a UI surface.
pub const UiSurface = struct {
    /// Generational handle of this surface.
    id: UiSurfaceId,
    /// Coordinate and presentation mode of this surface.
    mode: UiSurfaceMode,
    /// Logical width of the surface in UI units.
    width: f32,
    /// Logical height of the surface in UI units.
    height: f32,
    /// DPI scale factor applied to this surface.
    dpi_scale: f32 = 1.0,
    /// Whether the surface is currently active for layout, hit testing, and rendering.
    active: bool = true,
};

/// Internal slot storing a surface entry and its generational state.
const SurfaceSlot = struct {
    surface: UiSurface,
    generation: u32,
    alive: bool,
};

/// Generational registry managing `UiSurface` instances.
pub const UiSurfaceRegistry = struct {
    allocator: std.mem.Allocator,
    slots: std.ArrayList(SurfaceSlot),
    free_indices: std.ArrayList(u32),

    /// Initialize an empty `UiSurfaceRegistry`.
    pub fn init(allocator: std.mem.Allocator) UiSurfaceRegistry {
        return .{
            .allocator = allocator,
            .slots = .empty,
            .free_indices = .empty,
        };
    }

    /// Release all memory owned by the registry.
    pub fn deinit(self: *UiSurfaceRegistry) void {
        self.slots.deinit(self.allocator);
        self.free_indices.deinit(self.allocator);
    }

    /// Create a new `UiSurface` with the given mode, dimensions, and DPI scale, returning its generational `UiSurfaceId`.
    pub fn create(self: *UiSurfaceRegistry, mode: UiSurfaceMode, width: f32, height: f32, dpi_scale: f32) !UiSurfaceId {
        if (self.free_indices.pop()) |idx| {
            var slot = &self.slots.items[idx];
            slot.alive = true;
            const id = UiSurfaceId{ .index = idx, .generation = slot.generation };
            slot.surface = .{
                .id = id,
                .mode = mode,
                .width = width,
                .height = height,
                .dpi_scale = dpi_scale,
                .active = true,
            };
            return id;
        }

        const idx: u32 = @intCast(self.slots.items.len);
        const gen: u32 = 1;
        const id = UiSurfaceId{ .index = idx, .generation = gen };
        try self.slots.append(self.allocator, .{
            .surface = .{
                .id = id,
                .mode = mode,
                .width = width,
                .height = height,
                .dpi_scale = dpi_scale,
                .active = true,
            },
            .generation = gen,
            .alive = true,
        });
        return id;
    }

    /// Destroy the surface identified by `id`, invalidating future lookups with that handle.
    pub fn destroy(self: *UiSurfaceRegistry, id: UiSurfaceId) void {
        if (id.index >= self.slots.items.len) return;
        var slot = &self.slots.items[id.index];
        if (!slot.alive or slot.generation != id.generation) return;
        slot.alive = false;
        slot.generation +%= 1;
        if (slot.generation == 0) slot.generation = 1;
        self.free_indices.append(self.allocator, id.index) catch {};
    }

    /// Resolve a `UiSurfaceId` to a mutable `UiSurface` pointer, or `null` if stale or invalid.
    pub fn resolve(self: *UiSurfaceRegistry, id: UiSurfaceId) ?*UiSurface {
        if (id.index >= self.slots.items.len) return null;
        const slot = &self.slots.items[id.index];
        if (!slot.alive or slot.generation != id.generation) return null;
        return &slot.surface;
    }

    /// Update the logical dimensions and DPI scale of the surface identified by `id`.
    /// Returns `true` if the surface was found and updated, or `false` if `id` is invalid.
    pub fn resize(self: *UiSurfaceRegistry, id: UiSurfaceId, width: f32, height: f32, dpi_scale: f32) bool {
        const surf = self.resolve(id) orelse return false;
        surf.width = width;
        surf.height = height;
        surf.dpi_scale = dpi_scale;
        return true;
    }
};

/// Map normalized planar UV coordinates `(u, v)` in `[0, 1]` to local surface coordinates `(x, y)`.
/// Inputs outside `[0, 1]` are clamped to the surface bounds.
pub fn mapPlanarUvToLocal(u: f32, v: f32, surface_w: f32, surface_h: f32) struct { x: f32, y: f32 } {
    const cu = std.math.clamp(u, 0.0, 1.0);
    const cv = std.math.clamp(v, 0.0, 1.0);
    return .{
        .x = cu * @max(0.0, surface_w),
        .y = cv * @max(0.0, surface_h),
    };
}
