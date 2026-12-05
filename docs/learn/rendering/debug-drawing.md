# Debug drawing

Visualize spatial data and gameplay diagnostics.

Use the `zengy.renderer.gizmos` and `geometry` namespaces for debug shapes when registered. Enable desktop `renderer.editor_tools` for the relevant modules. Draw a line from a query origin to its hit, or show bounds for a selected entity. Keep debug draw calls out of shipping hot paths where possible. Gizmos are diagnostic rendering, not collision shapes or an editor SDK.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/renderer/gizmos/gizmos.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/gizmos/gizmos.zig)
- [src/renderer/geometry/shapes.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/geometry/shapes.zig)
- [examples/visual-gizmos/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/visual-gizmos/main.zig)
