# Lua lifecycle

The runtime attempts optional `start`, `update`, `fixed_update`, `destroy` and desktop `on_ui_action` functions using its hook tracker. The provider loads script functions in its own environment and invokes by name. Arguments pass through the host's invocation contract; consult provider tests before assuming Python-style numeric or payload coercions. Handle missing callbacks and errors without assuming a full Lua game framework.

## See also

- [First Script](first-script.md)

## Source reference

- [packages/scripting/lua/src/scripting_lua.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/lua/src/scripting_lua.zig)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
