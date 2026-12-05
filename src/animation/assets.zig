//! Animation controller asset schema, validation, and `Animator` ECS component.

const parameters = @import("parameters.zig");
const state_machine = @import("state_machine.zig");
const blend_space = @import("blend_space.zig");
const layers = @import("layers.zig");
const root_motion = @import("root_motion.zig");

/// Validation errors returned by `AnimationControllerAsset.validate`.
pub const ControllerValidationError = error{
    EmptyControllerName,
    EmptyParameterName,
    DuplicateParameterId,
    InvalidBlendSpaceReference,
} || state_machine.ValidationError;

/// Authorable animation controller asset bundling parameters, state machines, and blend spaces.
pub const AnimationControllerAsset = struct {
    name: []const u8 = "",
    version: u32 = 1,
    parameters: []const parameters.ParameterDef = &.{},
    state_machines: []const state_machine.AnimationStateMachine = &.{},
    blend_spaces_1d: []const blend_space.BlendSpace1D = &.{},
    blend_spaces_2d: []const blend_space.BlendSpace2D = &.{},

    fn hasBlendSpace1D(self: *const AnimationControllerAsset, id: u32) bool {
        for (self.blend_spaces_1d) |bs| {
            if (bs.id == id) return true;
        }
        return false;
    }

    fn hasBlendSpace2D(self: *const AnimationControllerAsset, id: u32) bool {
        for (self.blend_spaces_2d) |bs| {
            if (bs.id == id) return true;
        }
        return false;
    }

    /// Validates the controller name, parameter definitions, state machines, and blend space references.
    pub fn validate(self: *const AnimationControllerAsset) ControllerValidationError!void {
        if (self.name.len == 0) return error.EmptyControllerName;

        for (self.parameters, 0..) |p, i| {
            if (p.name.len == 0) return error.EmptyParameterName;
            for (self.parameters[i + 1 ..]) |other| {
                if (other.id == p.id) return error.DuplicateParameterId;
            }
        }

        for (self.state_machines) |*sm| {
            try sm.validate();
            for (sm.states) |st| {
                switch (st.kind) {
                    .clip => {},
                    .blend_space_1d => |bs_id| {
                        if (!self.hasBlendSpace1D(bs_id)) return error.InvalidBlendSpaceReference;
                    },
                    .blend_space_2d => |bs_id| {
                        if (!self.hasBlendSpace2D(bs_id)) return error.InvalidBlendSpaceReference;
                    },
                }
            }
        }
    }
};

/// ECS component driving a multi-layer animation state machine controller on an entity.
pub const Animator = struct {
    /// Maximum number of concurrent animation layers supported by `Animator`.
    pub const MAX_LAYERS: usize = 4;

    controller_id: u64 = 0,
    params: parameters.ParameterSet = .{},
    layers: [MAX_LAYERS]layers.AnimationLayer = @splat(.{}),
    layer_count: usize = 0,
    root_motion: root_motion.RootMotionDelta = .{},
    enabled: bool = true,
};
