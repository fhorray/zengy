# Python input

```python
from zengy import Key
import zengy

if zengy.input.is_key_down(Key.SPACE):
    zengy.log("Space held")
```

`Key.A` through `Key.Z`, arrow keys and other supported constants are in `Key.pyi`. The input module provides mouse coordinates, held mouse state and click transition. Input is synchronized by the desktop runtime; a headless test is not a physical device test. No arbitrary gamepad or physics API is promised.

## See also

- [Readme](README.md)

## Source reference

- [packages/scripting/python/src/scripting_python.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/python/src/scripting_python.zig)
- [packages/scripting/python/typings/zengy/__init__.pyi](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/python/typings/zengy/__init__.pyi)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
