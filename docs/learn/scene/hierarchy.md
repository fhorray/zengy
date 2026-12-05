# Hierarchy

Attach a weapon or decoration to a parent object.

Use scene graph `reparent` to change parent links, with cycle checking and an option to preserve world transform. Decide what happens on deletion using `despawnNode` policies (`cascade`, `orphan`, `reparent_to_parent`). Let the transform propagation systems update derived global values; avoid writing derived transforms as independent authoritative data.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/scene/graph.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/graph.zig)
- [src/scene/incremental.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/incremental.zig)
