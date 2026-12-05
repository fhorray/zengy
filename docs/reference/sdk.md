# SDK and profiles

**Namespace:** `@import("zengy")`

Public build modules: `zengy`, `engine`, `physics`, `zengy_testing`. Prefer the integrated facade. Headless is the default build profile; desktop must be selected at build time and runtime. Desktop-only namespaces include `platform.sdl3`, `renderer.wgpu` and audio providers. Headless `zengy.audio` is the contract, whereas desktop uses `zengy.audio.core`. The SDK does not expose every internal example module. Bootstrap config selects profile, renderer UI/Helios/editor tools and rendering options. See source for exact public namespace mappings.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/zengy.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/zengy.zig)
- [src/zengy_headless.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/zengy_headless.zig)
- [src/bootstrap/profiles.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/bootstrap/profiles.zig)
- [build/modules.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build/modules.zig)
