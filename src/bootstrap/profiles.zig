//! Supported startup profiles for the integrated SDK.

/// Describes the application capabilities selected for an SDK build.
pub const Profile = enum {
    /// Deterministic simulation without SDL3 or a GPU backend.
    headless,
    /// Native desktop startup using SDL3 and wgpu-native.
    desktop,
};
