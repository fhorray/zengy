# Input

**Namespace:** `zengy.platform.input`, `platform.window`, `platform.haptics`

`InputService` handles raw window input; `KeyInput`, `MouseInput`, `Gamepads`, and `GamepadState` expose typed device state. `input.advanced.Mapper(Action)` maps those controls to application-defined typed actions without polling hardware or depending on SDL. Sample it once after device and UI processing, then drain its ordered edge events at fixed-tick boundaries; frame values remain readable until the next sample.

Each dense action enum value has an `ActionSpec` selecting button, scalar, or vector output. Add priority contexts for gameplay, menus, or dialogue, bind keyboard, mouse, wheel, and gamepad controls, and choose consuming or pass-through behavior. Bindings support chords, scale, inversion, axis dead zones, and vector normalization. `saveSettings` and `loadSettings` exchange versioned JSON bytes; the application owns storage and stable action names. `saveDefaults` / `resetDefaults` provide remapping reset support. Device change and gamepad connection notifications are exposed on the mapper.

Build a `Snapshot` from the canonical input service and gamepad state after platform polling. Pass actual window focus to `Snapshot.capture`; focus loss neutralizes held controls and produces releases. Fixed-tick event queues have bounded capacity and sampling reports overflow without partially changing mapper state. Held and repeat timing uses unscaled seconds supplied to `sample`. Gamepad values are provider-dependent. `InputRecording` and `InputPlayback` support raw input replay. Haptics capabilities differ by device; SDL3 provider is desktop-only.

The runnable consumer example uses synthetic keyboard and pointer events, so it works in CI without hardware: `zig build run-input-actions`. It demonstrates an inventory context consuming a click that would otherwise invoke the gameplay tool.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/platform/window/window.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/platform/window/window.zig)
- [src/platform/input/input.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/platform/input/input.zig)
- [src/platform/input/haptics/haptics.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/platform/input/haptics/haptics.zig)
