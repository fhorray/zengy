# Python API reference

| Function | Purpose |
| --- | --- |
| `log(msg, level="info")` | Log debug/info/warn/error. |
| `spawn_entity() -> int` | Create entity handle. |
| `is_alive(entity) -> bool` | Validate handle. |
| `post_event(name, payload="", entity=0)` | Queue event. |
| `draw_rect(x,y,w,h,r=1,g=1,b=1,a=1)` | Queue rectangle. |
| `clear_draw_queue()` | Clear draw commands. |
| `input.is_key_down(key)` | Held key. |
| `input.mouse_x()` / `mouse_y()` | Pointer position. |
| `input.is_mouse_down()` / `was_mouse_clicked()` | Mouse state/transition. |

The generated stubs are the authoritative editor surface. PocketPy is compiled with OS facilities disabled; it is not general CPython package compatibility or a security sandbox for arbitrary untrusted native code. Up to 15 concurrent Python VM slots; unloading a script does not remove its PocketPy module until VM destruction.

## See also

- [Readme](README.md)

## Source reference

- [packages/scripting/python/src/scripting_python.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/python/src/scripting_python.zig)
- [packages/scripting/python/typings/zengy/__init__.pyi](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/python/typings/zengy/__init__.pyi)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
