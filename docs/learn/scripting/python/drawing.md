# Python drawing

```python
import zengy

def update(dt):
    zengy.draw_rect(20, 20, 80, 40, 0.2, 0.8, 0.4, 1.0)
```

The rectangle queue is rebuilt per frame; positions and sizes are screen-space values. RGBA channels are normalized. `clear_draw_queue()` clears queued rectangles. There is no exposed script mesh/material/physics API in this provider revision.

## See also

- [Readme](README.md)

## Source reference

- [packages/scripting/python/src/scripting_python.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/python/src/scripting_python.zig)
- [packages/scripting/python/typings/zengy/__init__.pyi](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/python/typings/zengy/__init__.pyi)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
