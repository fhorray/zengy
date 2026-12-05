# Shaders and effects

Extend rendering with WGSL at supported hook points.

The active PBR pipeline exposes owner-aware Prism hooks at `before_opaque`, `after_opaque`, `before_tonemap`, and `after_tonemap`. Declare the resources you read or write; depth is read-only at the eligible middle points. The Fog of War example registers an actual WGSL overlay and GPU test. A generic graph pass is not automatically executed in the PBR pipeline. For a new shader, first choose the correct hook, then test its output and resource cleanup.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/renderer/prism/core/extensions.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/prism/core/extensions.zig)
- [examples/plugins/fog-of-war/plugin.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/plugins/fog-of-war/plugin.zig)
