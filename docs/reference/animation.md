# Animation

**Namespace:** `zengy.animation`

`AnimationClip.init(allocator,duration_s)`, `addTrack(bone_index,channel,keyframes)`, `addEvent`, `sample(time_s,pose)`, `deinit`; `AnimationPlayer.advance(clip,delta_s,allocator,out_events)`, `seek`; `Skeleton.init(allocator,bones)`, `bindPose`, `computeGlobalPose`, `deinit`; `blendPose(from,to,weight,output)`. All are CPU foundations, not a renderer-bound animation graph.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/animation.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/animation.zig)
