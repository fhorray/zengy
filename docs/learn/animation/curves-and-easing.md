# Curves and easing

Create smooth movement and transitions.

```zig
const t = zengy.curves.ease(.ease_in_out, 0.5);
const x = zengy.curves.lerp(0, 100, t);
_ = x;
```
Use cubic Bezier or Catmull-Rom sampling for more complex paths. Curves are CPU math; a system must apply them to a camera, UI property or entity transform. Keep normalized progress separate from elapsed seconds.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/core/curves.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/curves.zig)
