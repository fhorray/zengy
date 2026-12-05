# Shadows

Balance visibility, bias and rendering cost.

Directional light supports cascade configuration (distance, overlap, count) and depth/normal bias; point and spot lights have separate shadow settings. PCSS is an optional configuration. Begin with one shadow-casting light and compare a static scene before adjusting multiple variables. Too little bias can cause acne; too much can detach shadows. Local atlas capacity, quality settings and the chosen render path constrain results. Do not assume every light shape casts shadows.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/renderer/render_3d/pbr.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/render_3d/pbr.zig)
- [src/renderer/prism/passes/shadows.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/prism/passes/shadows.zig)
