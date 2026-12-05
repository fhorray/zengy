# Relationships

Model ownership, groups and links without embedding raw pointers.

`zengy.core.RelationshipSet(Relation)` provides a typed relationship container. Scene parent-child links are a separate graph contract; use scene reparenting for transform hierarchies. A relationship does not automatically define gameplay ownership or save behavior. Validate linked entities after despawn and document whether deleting a parent should cascade, orphan or reparent children.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/core/relationships.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/relationships.zig)
- [src/scene/graph.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scene/graph.zig)
