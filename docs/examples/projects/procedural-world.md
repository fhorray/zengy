# Procedural world

> **Availability:** SDK / headless

Run `zig build run-procedural-world` and `zig build test-procedural-world`. Generate seeded chunks and move the active window. Verify overlapping chunks persist and distant chunks despawn. The example stores sample heights, not rendered terrain or physical heightfields. Build mesh generation and collision integration separately.

## See also

- [Readme](../README.md)

## Source reference

- [examples/plugins/procedural-world/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/plugins/procedural-world/main.zig)
