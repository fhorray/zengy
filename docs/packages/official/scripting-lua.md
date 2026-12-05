# Lua runtime

> **Availability:** Integrated provider

Lua 5.4.7 is available through the SDK and current manifest runtime. Create a `.lua` file manually and set `entry_script` in `game.toml`. The provider supplies `engine.log`, `engine.spawn_entity` and `engine.post_event`. It is not in the current CLI installable catalog, and no language-selection CLI flag is intended.

## See also

- [Using Packages](../using-packages.md)
- [Readme](../../learn/scripting/README.md)

## Source reference

- [packages/scripting/lua/src/scripting_lua.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/lua/src/scripting_lua.zig)
