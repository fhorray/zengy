# Extending rendering

Insert a pass at a documented Prism hook.

Register with `zengy.renderer.prism.registerPluginHook(app, descriptor)` during build. Hooks are ordered by point, priority and ID, and revoked by owner. `scene_color` is available before/after opaque and before tonemap; read-only depth at after opaque/before tonemap; frame color is writable after tonemap. Declare all access; do not retain frame resources beyond their lifetime. Test the production PBR path using the Fog of War example and GPU test. A generic PassGraph registration does not automatically execute a pass.

## See also

- [Readme](README.md)
- [Using Packages](../using-packages.md)

## Source reference

- [src/renderer/prism/core/extensions.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/prism/core/extensions.zig)
- [src/renderer/prism/prism.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/prism/prism.zig)
- [examples/plugins/fog-of-war/plugin.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/plugins/fog-of-war/plugin.zig)
