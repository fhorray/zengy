# Playback

Advance a clip and control its timeline.

`AnimationPlayer.advance(clip, delta_s, allocator, out_events)` advances time and appends crossed events; `seek` moves to a specified time. Playback supports once and looping modes, including reverse speed. Keep event storage bounded or clear it between updates. Stop advancing to pause. This player is CPU data, not an automatic renderer-bound component.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/core/animation.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/animation.zig)
