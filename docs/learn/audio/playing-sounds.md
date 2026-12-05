# Playing sounds

Play a short effect in response to gameplay.

```zig
const audio = zengy.audio.core; // Desktop SDK namespace
const service = app.resources.get(audio.AudioService) orelse return error.MissingAudio;
const source = try service.loadFromBytes(wav_bytes, .wav);
const playback = try service.play(source, .{});
```
This fragment assumes valid WAV bytes and an active audio provider. Retain handles only while valid, stop playback or let it finish, and unload the source when no longer needed. Headless SDK exposes audio directly under `zengy.audio`; it does not imply hardware playback.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/audio/audio.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/audio/audio.zig)
- [examples/visual-audio/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/visual-audio/main.zig)
