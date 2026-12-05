# Occlusion fade

> **Availability:** SDK / headless contract

Run `zig build run-occlusion-fade` and `zig build test-occlusion-fade`. The example calculates camera-to-focus segment intersection against occluder boxes and updates `FadeState.alpha`. A renderer/material adapter must consume the output; the example does not implement complete transparency rendering. Verify fade restoration when the camera line is clear.

## See also

- [Readme](../README.md)

## Source reference

- [examples/plugins/occlusion-fade/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/plugins/occlusion-fade/main.zig)
