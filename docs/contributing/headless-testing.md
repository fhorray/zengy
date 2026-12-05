# Headless testing

Run `zig build run-headless`, `zig build test-physics-scenes`, `zig build test-gameplay-plugins` and other focused headless targets. The headless SDK avoids initializing SDL3 or wgpu. Use bounded fixed ticks, explicit inputs and deterministic fixtures. Headless physics scenes use a reference backend; actual native solver tests remain separate. For script projects use `zengy run --headless --ticks 60`; the runner reports JSON with tick/physics information. Headless success is not proof of GPU correctness.

## See also

- [Readme](README.md)

## Source reference

- [examples/physics/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/physics/main.zig)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
- [build/examples.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build/examples.zig)
