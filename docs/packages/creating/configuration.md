# Configuration

Provide typed settings without global mutable defaults.

A configurable plugin defines `Config`, `Config.eql(a,b) bool`, and `build(app, config) !void`. Use `app.addPluginWithConfig` at the consumer. Equal duplicate configs are idempotent; conflicting ones fail. Store runtime configuration in a resource. Avoid comparing padding bytes or pointers as configuration equality; compare semantic fields.

## See also

- [Readme](README.md)
- [Using Packages](../using-packages.md)

## Source reference

- [src/core/app.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/app.zig)
