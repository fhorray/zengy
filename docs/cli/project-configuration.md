# game.toml

```toml
[game]
title = "My Game"
width = 1280
height = 720
mode = "2d"
entry_script = "scripts/main.py"
plugins = []
```
`title` defaults to `Zengy Game`; dimensions default to 1280 × 720 and must be positive. `mode` defaults to `2d`; `headless` has a dedicated runtime path, other values do not select a complete specialized game template. `entry_script` and `ui` default to an empty string. Set `ui` to a supported markup file if needed. `.lua` chooses the built-in Lua provider; other script extensions currently fall back to Python. `plugins` is an array of strings; see install for the dual install/runtime semantics. There is no language option in the intended CLI, and a community scripting package must document its own configuration.

## See also

- [Readme](README.md)

## Source reference

- [src/serialization/toml/toml_format.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/serialization/toml/toml_format.zig)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
