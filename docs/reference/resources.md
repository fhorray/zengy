# Resources

**Namespace:** `zengy.core.ResourceRegistry`

`insert(T,value) !void`, `get(T) ?*T`, `getConst(T) ?*const T`, `contains(T) bool`, `remove(T) bool`. One resource per type identity. Use a typed configuration or service state, not strings pretending to be global object IDs. Removal invalidates pointers; define ownership of nested allocations explicitly.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/resources.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/resources.zig)
