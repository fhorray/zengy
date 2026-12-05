# Indirect lighting

Understand optional global illumination and screen-space limits.

Helios is optional in the desktop renderer configuration (`renderer.helios = true`). It supplies lighting contracts and GI algorithms; actual support depends on the selected renderer and resources. Screen-space effects cannot recover off-screen or occluded geometry reliably. Do not infer hardware ray tracing from the existence of ray-query interfaces. Inspect the current capabilities and compare repeatable captures before enabling expensive features.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/renderer/helios/helios.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/helios/helios.zig)
- [src/renderer/prism/prism.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/prism/prism.zig)
- [src/bootstrap/profiles.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/bootstrap/profiles.zig)
