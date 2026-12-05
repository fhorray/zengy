# Your first game

In a terminal, create a new project in a directory that does not already exist.

```sh
zengy new my-game
cd my-game
zengy run
```

The generated project uses an embedded Python starter. A blue rectangle can be moved with WASD or the arrow keys in the intended desktop runtime. The source currently requests UI conditionally but also resolves a UI service; if startup fails, report the exact error and use the troubleshooting guide rather than assuming the package is missing.

Replace `scripts/main.py` with this minimal version to learn how the update loop works:

```python
import zengy
from zengy import Key

x = 600.0
y = 320.0

def start():
    zengy.log("Game started")

def update(dt):
    global x, y
    speed = 300.0 * float(dt)
    if zengy.input.is_key_down(Key.A):
        x -= speed
    if zengy.input.is_key_down(Key.D):
        x += speed
    if zengy.input.is_key_down(Key.W):
        y -= speed
    if zengy.input.is_key_down(Key.S):
        y += speed
    zengy.draw_rect(x, y, 64.0, 64.0, 0.25, 0.75, 1.0, 1.0)
```

Run again. Change the speed, rectangle size or color and observe the difference. `dt` is elapsed time supplied by the runtime; converting to float matches the generated starter. Drawing is queued each frame, so draw inside `update` rather than only in `start`.

To exercise startup and update without a window:

```sh
zengy run --headless --ticks 60
```

Headless mode is not a visual test. The future generic starter will not force a scripting runtime; this page describes the current one. For complete engine APIs, follow the Zig SDK path.

## See also

- [Project Structure](project-structure.md)
- [Zig Projects](zig-projects.md)
- [Readme](../learn/scripting/python/README.md)

## Source reference

- [tools/cli/project.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/project.zig)
- [apps/runtime/src/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/main.zig)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
