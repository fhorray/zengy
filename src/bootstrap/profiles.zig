//! Supported startup profiles for the integrated SDK.

/// Describes the application capabilities selected for an SDK build.
pub const Profile = enum {
    /// Deterministic simulation without SDL3 or a GPU backend.
    headless,
    /// Native desktop startup using SDL3 and wgpu-native.
    desktop,
};

/// Selects optional desktop rendering subsystems. Headless builds accept the shape for API
/// compatibility, but cannot initialize the selected desktop features.
pub const RendererConfig = struct {
    /// Register UI widgets and the Plume toolkit on the shared UI tree and draw pipeline.
    ui: bool = true,
    /// Register the optional Helios indirect-lighting service.
    helios: bool = false,
    /// Register editor-oriented gizmos, shapes, diagnostics, and picking helpers.
    editor_tools: bool = false,
};
