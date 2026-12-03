# `input` (`official.input`)

Bevy-inspired ergonomic input contract (`engine.input.state/1`) built on top of [`window`](../../window/core/README.md) (`engine.input/1`).

## Features

- **`KeyCode` & `MouseButton`**: Typed keyboard scancodes (`key_a`..`key_z`, `digit_0`..`digit_9`, `f1`..`f12`, arrows, modifiers) and mouse buttons.
- **`ButtonInput(T)` (`KeyInput`, `MouseInput`, `GamepadButtonInput`)**: `.pressed()`, `.justPressed()`, `.justReleased()`, `.anyPressed()`, `.anyJustPressed()`. Keyboard and mouse handles are views over the active `window.InputService`; they do not own copied state.
- **`GamepadButton` & `GamepadAxis`**: Agnostic D-Pad, face buttons (`south`/`east`/`west`/`north`), bumpers, analog/digital triggers, thumbsticks, DualSense `touchpad`, and deadzone-filtered `leftStick()`/`rightStick()`/`dpad()`.
- **`Gamepads` & `GamepadBackendVTable`**: Up to 4 simultaneous gamepads populated by any optional hardware provider (such as `input-sdl3`).
- **`AccumulatedMouseMotion` & `AccumulatedMouseScroll`**: Read views with `position()`, `delta()` and per-frame wheel `delta()` accessors backed by `window.InputService`.
- **Frame semantics**: The active platform provider calls `InputService.beginFrame()` before collecting events. Digital edge flags and pointer/wheel deltas then remain visible through all fixed-update substeps of that rendered frame. `syncInputSystem` remains as a compatibility function and only polls gamepads; no keyboard/mouse copy system is registered.
- **Input replay**: `InputRecording` captures ordered keyboard/mouse transitions, pointer movement, scroll, text, modifiers, and frame delta. `InputPlayback.step` applies one frame to a canonical `window.InputService`; `recordFrameWithGamepads` and `stepWithGamepads` add gamepad slot snapshots while leaving the active backend intact. Playback can be rewound.
