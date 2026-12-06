# Reflection and schemas

**Namespace:** `zengy.core.TypeRegistry`, `ReflectValue`

Register versioned component schemas with stable namespace/type names and field descriptors. `ReflectValue` represents scalar/array/object/optional/tagged values with clone, path get/set, equality and diff operations. `serializeWorldFiltered` selects entity and stable-type sets; null selection means all, empty means none. The current world snapshot format is v3 and stores persistent entity GUIDs, a GUID high-water mark, and entity-reference targets as GUIDs. Older world snapshot formats are rejected. References to absent regions remain pending in `World` and can be resolved after streaming. Registered component migrations upgrade schema versions; do not serialize pointers or backend handles. Plugin schema registration associates owners.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/reflection.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/reflection.zig)
- [src/core/app.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/app.zig)
