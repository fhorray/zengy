# Lua API reference

The built-in global `engine` contains `log`, `spawn_entity`, and `post_event`. `log` writes to diagnostics; `spawn_entity` obtains an ECS handle; `post_event` forwards named events to the host bridge. The provider captures Lua execution errors. It does not expose the Python rectangle/input API or the full Zig physics/rendering API. Consult the provider source and tests for precise argument rules.

## See also

- [First Script](first-script.md)

## Source reference

- [packages/scripting/lua/src/scripting_lua.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/lua/src/scripting_lua.zig)
- [packages/scripting/lua/tests/scripting_lua_tests.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/lua/tests/scripting_lua_tests.zig)
