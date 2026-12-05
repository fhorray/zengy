# First Lua script

Create `scripts/main.lua` manually and set `entry_script = "scripts/main.lua"` in `[game]` of `game.toml`. No CLI language selector is needed.

```lua
function start()
    engine.log("Hello from Lua")
end
```

Run `zengy run --headless --ticks 5`. The manifest runtime recognizes `.lua`; this built-in behavior does not automatically support any other extension. Follow the provider's own documentation for a different scripting package.

## See also

- [Api Reference](api-reference.md)

## Source reference

- [packages/scripting/lua/src/scripting_lua.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/lua/src/scripting_lua.zig)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
