# UI

**Namespace:** `zengy.ui.core`, `widgets`, `plume`, `markup`

`UiTree.createNode(parent_idx,desc) !usize`, `idOf`, `resolveId`, `findById`, `removeSubtree`, `clearChildren`, `layoutTree`, `hitTest`, `handlePointerClick`, `setFocus`, `paint`. `UiStyle` defines flex-like layout and appearance; `UiNodeDescriptor` defines kind, text, action and interaction flags. Plume supplies higher-level widgets. `markup.parseIntoTree(allocator,source,tree)` handles a small declarative subset. UI events use `ui.action`.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/ui/ui_core.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/ui/ui_core.zig)
- [src/ui/plume/ui_plume.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/ui/plume/ui_plume.zig)
- [packages/ui/markup/src/ui_markup.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/ui/markup/src/ui_markup.zig)
