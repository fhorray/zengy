# `window` (`official.window`)

Optional headless window and input contract package (`engine.window/1`, `engine.input/1`).

## Features

- **Window lifecycle**: Generational `WindowHandle` management (`create`, `resize`, `requestClose`, `destroy`).
- **Input tracking**: Canonical per-frame keyboard/mouse state, ordered digital transitions, pointer/wheel deltas, modifiers, text input, and cursor requests via `InputService`. `beginFrame()` clears frame edges and deltas; `releaseAll()` clears held controls on focus loss.
- **Event integration**: Emits `window.resized` and `window.close_requested` events via `EventBus`.
- **Headless-first**: Compiles without any OS windowing or SDL dependencies; swap with [`window-sdl3`](../sdl3/README.md) for native windows.
