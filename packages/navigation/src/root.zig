//! Optional Recast/Detour provider and character-agent integration for zengy navigation.

/// Offline triangle-soup cooking, source fingerprints, and profile settings.
pub const bake = @import("bake.zig");
/// Recast/Detour navigation service provider.
pub const provider = @import("provider.zig");
/// ECS agent component and MovementIntent steering systems.
pub const agents = @import("agents.zig");
/// Mesh, path, and agent debug rendering helpers.
pub const debug = @import("debug.zig");
/// Engine module registration for the provider and agent system.
pub const plugin = @import("plugin.zig");

/// Recast provider implementation.
pub const RecastProvider = provider.RecastProvider;
/// Agent component.
pub const NavigationAgent = agents.NavigationAgent;
/// Agent pathfinding and steering state.
pub const AgentState = agents.AgentState;
/// Engine module descriptor.
pub const module = plugin.module;
