# Post-processing

Tune the final image after lighting.

The Prism/PBR pipeline includes HDR-related exposure, tonemapping, screen transport, anti-aliasing and other passes. Desktop bootstrap accepts `rendering.anti_aliasing` (`none`, `fxaa`, `taa`), `resolution_scale` and `allow_fallback`. Default AA is FXAA. TAA has motion vectors and history in the current PBR path; camera cuts and resize invalidate history. Set strict fallback behavior if you need to detect unsupported configurations. Use the visual PBR/Prism examples rather than assume a post-process volume editor exists.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/bootstrap/profiles.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/bootstrap/profiles.zig)
- [src/renderer/prism/README.md](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/prism/README.md)
- [src/renderer/render_3d/gpu/pbr/renderer.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/render_3d/gpu/pbr/renderer.zig)
