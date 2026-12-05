# Animation clips

Define a timed channel of keyframes.

`zengy.AnimationClip.init(allocator, duration_s)` creates a clip. `addTrack(bone_index, channel, keyframes)` registers sorted keyframes for translation, rotation or scale. `sample(time_s, pose)` writes into caller-provided transforms. Deinitialize clips; validate indices and sample within the duration. Use a clip for procedural object motion before tackling skeletal rendering.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/core/animation.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/animation.zig)
