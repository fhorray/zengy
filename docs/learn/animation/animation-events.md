# Animation events

Trigger gameplay at a point on a clip.

Add a `ClipEvent` with `time_s`, name and optional payload. `AnimationPlayer.advance` emits crossed events into a caller-provided array list. Process all crossed events if one frame spans several keys or loops. Define your own mapping to footstep audio or effects; do not assume events are automatically posted to the game bus.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/core/animation.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/animation.zig)
