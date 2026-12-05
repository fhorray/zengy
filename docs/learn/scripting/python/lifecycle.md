# Script lifecycle

Define optional `start()` and `destroy()` callbacks, `update(dt)` for frames, `fixed_update(dt)` for fixed ticks and `on_ui_action(payload)` for desktop UI. Convert `dt` to float when doing arithmetic, following the starter. Missing hooks are tolerated by the runtime tracker; repeated failures are tracked and logged. Do not assume script errors abort the game. Avoid heavy work on every update.

## See also

- [Readme](README.md)

## Source reference

- [packages/scripting/python/src/scripting_python.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/python/src/scripting_python.zig)
- [packages/scripting/python/typings/zengy/__init__.pyi](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/python/typings/zengy/__init__.pyi)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
