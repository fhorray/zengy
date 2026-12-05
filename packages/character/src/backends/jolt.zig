//! Jolt Physics `CharacterVirtual` adapter implementing `CharacterBackendVTable`.
//!
//! Uses a comptime generic over the `physics_jolt` module so `packages/character`
//! compiles cleanly even when Jolt is not linked into the target binary.

const std = @import("std");
const components = @import("../components.zig");
const service = @import("../controller_service.zig");

const CharacterBackendVTable = service.CharacterBackendVTable;
const CharacterCreateDesc = service.CharacterCreateDesc;
const CharacterShapeDesc = service.CharacterShapeDesc;
const GroundState = components.GroundState;

/// Generic adapter bridging Jolt's `CharacterExtension` to `CharacterBackendVTable`.
///
/// Instantiate with `JoltCharacterAdapter(@import("physics_jolt"))` in applications
/// or integrations that link the Jolt backend.
pub fn JoltCharacterAdapter(comptime JoltMod: type) type {
    return struct {
        const Self = @This();

        allocator: std.mem.Allocator,
        extension: JoltMod.CharacterExtension,
        controllers: std.AutoHashMapUnmanaged(u64, JoltMod.JoltCharacterController) = .empty,
        next_handle: u64 = 1,

        /// Initializes the adapter by acquiring an owned handle to `extension`.
        /// Returns `error.MissingPhysicsBackend` if the underlying Jolt world is no longer alive.
        pub fn init(allocator: std.mem.Allocator, extension: *const JoltMod.CharacterExtension) !Self {
            const owned = extension.acquire() orelse return error.MissingPhysicsBackend;
            return .{
                .allocator = allocator,
                .extension = owned,
            };
        }

        /// Destroys all live Jolt character controllers and releases the extension handle.
        pub fn deinit(self: *Self) void {
            var it = self.controllers.valueIterator();
            while (it.next()) |ctrl| {
                ctrl.deinit();
            }
            self.controllers.deinit(self.allocator);
            self.extension.release();
        }

        /// Returns the `CharacterBackendVTable` bound to this adapter type.
        pub fn vtable() *const CharacterBackendVTable {
            return &VTABLE;
        }

        const VTABLE = CharacterBackendVTable{
            .create = createImpl,
            .destroy = destroyImpl,
            .update = updateImpl,
            .setPosition = setPositionImpl,
            .getPosition = getPositionImpl,
            .setVelocity = setVelocityImpl,
            .getVelocity = getVelocityImpl,
            .setShape = setShapeImpl,
            .getGroundState = getGroundStateImpl,
            .getGroundNormal = getGroundNormalImpl,
            .getGroundVelocity = getGroundVelocityImpl,
        };

        fn fromCtx(ctx: *anyopaque) *Self {
            return @ptrCast(@alignCast(ctx));
        }

        fn createImpl(ctx: *anyopaque, desc: CharacterCreateDesc) anyerror!u64 {
            const self = fromCtx(ctx);
            var ctrl = try self.extension.createCharacter(.{
                .shape = .{ .capsule = .{
                    .radius = desc.profile.capsule_radius,
                    .half_height = desc.profile.capsule_half_height,
                } },
                .position = desc.position,
                .max_strength = desc.profile.push_strength,
                .max_slope_angle_rad = desc.profile.max_slope_angle_rad,
                .entity = desc.entity,
            });
            errdefer ctrl.deinit();

            const handle = self.next_handle;
            self.next_handle += 1;
            try self.controllers.put(self.allocator, handle, ctrl);
            return handle;
        }

        fn destroyImpl(ctx: *anyopaque, handle: u64) void {
            const self = fromCtx(ctx);
            if (self.controllers.fetchRemove(handle)) |entry| {
                var ctrl = entry.value;
                ctrl.deinit();
            }
        }

        fn updateImpl(ctx: *anyopaque, handle: u64, dt: f32, gravity: [3]f32, step_height: f32) void {
            const self = fromCtx(ctx);
            const ctrl = self.controllers.getPtr(handle) orelse return;
            ctrl.update(dt, gravity, .{
                .walk_stairs_step_up = .{ 0, step_height, 0 },
                .stick_to_floor_step_down = .{ 0, -step_height, 0 },
            }) catch {};
        }

        fn setPositionImpl(ctx: *anyopaque, handle: u64, pos: [3]f32) void {
            const self = fromCtx(ctx);
            const ctrl = self.controllers.getPtr(handle) orelse return;
            ctrl.setPosition(pos);
        }

        fn getPositionImpl(ctx: *anyopaque, handle: u64) [3]f32 {
            const self = fromCtx(ctx);
            const ctrl = self.controllers.getPtr(handle) orelse return .{ 0, 0, 0 };
            return ctrl.getPosition();
        }

        fn setVelocityImpl(ctx: *anyopaque, handle: u64, vel: [3]f32) void {
            const self = fromCtx(ctx);
            const ctrl = self.controllers.getPtr(handle) orelse return;
            ctrl.setLinearVelocity(vel);
        }

        fn getVelocityImpl(ctx: *anyopaque, handle: u64) [3]f32 {
            const self = fromCtx(ctx);
            const ctrl = self.controllers.getPtr(handle) orelse return .{ 0, 0, 0 };
            return ctrl.getLinearVelocity();
        }

        fn setShapeImpl(ctx: *anyopaque, handle: u64, shape: CharacterShapeDesc) bool {
            const self = fromCtx(ctx);
            const ctrl = self.controllers.getPtr(handle) orelse return false;
            return ctrl.setShape(.{ .capsule = .{
                .radius = shape.radius,
                .half_height = shape.half_height,
            } }, 0.02) catch false;
        }

        fn getGroundStateImpl(ctx: *anyopaque, handle: u64) GroundState {
            const self = fromCtx(ctx);
            const ctrl = self.controllers.getPtr(handle) orelse return .in_air;
            return switch (ctrl.getGroundState()) {
                .on_ground => .on_ground,
                .on_steep_ground => .on_steep_ground,
                .not_supported => .not_supported,
                .in_air => .in_air,
            };
        }

        fn getGroundNormalImpl(ctx: *anyopaque, handle: u64) [3]f32 {
            const self = fromCtx(ctx);
            const ctrl = self.controllers.getPtr(handle) orelse return .{ 0, 1, 0 };
            return ctrl.getGroundNormal();
        }

        fn getGroundVelocityImpl(ctx: *anyopaque, handle: u64) [3]f32 {
            const self = fromCtx(ctx);
            const ctrl = self.controllers.getPtr(handle) orelse return .{ 0, 0, 0 };
            return ctrl.getGroundVelocity();
        }
    };
}
