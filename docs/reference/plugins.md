# Plugin registration

**Namespace:** `zengy.App`

`addPlugin(Plugin)`, `addPluginWithConfig`, `ensurePlugin`, `hasPlugin`, `isPluginActive`, `pluginState`, `currentPluginOwnerId`, `registerPluginCleanup`, `registerPluginSchema`, `registerPluginMigration`. Stable `id`, `build` and optional lifecycle hooks; dependencies are plugin types. Native extensions use the separate `zengy.core.abi` host contract. Static registration is before initialization; no arbitrary hot reload.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/app.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/app.zig)
- [src/core/abi.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/abi.zig)
