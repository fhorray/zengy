# Dependencies

Compose packages without duplicating lifecycle graphs.

Declare `pub const dependencies = .{ OtherPlugin };` on a plugin type. `app.ensurePlugin` preserves previously selected configuration. Package dependencies are resolved by Zig, not the plugin lifecycle. Use capability requirements when implementing modules and verify the resulting order. Do not rely on registration order alone for inter-system ordering.

## See also

- [Readme](README.md)
- [Using Packages](../using-packages.md)

## Source reference

- [src/core/app.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/app.zig)
- [src/core/module_registry.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/module_registry.zig)
