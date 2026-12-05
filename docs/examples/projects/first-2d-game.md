# First 2D game

> **Availability:** Playable script exercise

Create the starter, then replace `scripts/main.py` with the following small collect-the-target game. Use WASD, collect the green rectangle, and watch the score in the log. No unimplemented physics or scripting calls are required.

```python
import zengy
from zengy import Key

x = 100.0
y = 100.0
target_x = 500.0
target_y = 300.0
score = 0

def update(dt):
    global x, y, target_x, target_y, score
    step = 220.0 * float(dt)
    if zengy.input.is_key_down(Key.W):
        y -= step
    if zengy.input.is_key_down(Key.S):
        y += step
    if zengy.input.is_key_down(Key.A):
        x -= step
    if zengy.input.is_key_down(Key.D):
        x += step
    x = max(0.0, min(x, 1248.0))
    y = max(0.0, min(y, 688.0))
    if abs(x - target_x) < 32 and abs(y - target_y) < 32:
        score += 1
        zengy.log("Score: " + str(score))
        target_x = 100.0 + float((score * 137) % 1000)
        target_y = 100.0 + float((score * 73) % 500)
    zengy.draw_rect(x, y, 32, 32, 0.2, 0.5, 1.0, 1.0)
    zengy.draw_rect(target_x, target_y, 32, 32, 0.3, 0.9, 0.4, 1.0)
```

Run `zengy run`. The target positions are deterministic and overlap is a simple screen-space check. Adjust dimensions if you change the manifest. This authored exercise is source-compatible in intent but not execution-tested for this archive.

## See also

- [Readme](../README.md)

## Source reference

- [tools/cli/project.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/project.zig)
- [packages/scripting/python/typings/zengy/__init__.pyi](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/python/typings/zengy/__init__.pyi)
