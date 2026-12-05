# Development setup

Clone only when contributing or working against an unreleased SDK:

```sh
git clone https://github.com/fhorray/zengy.git
cd zengy
git checkout feat/physics
zig version
zig build test --summary all
```

Use the revision's pinned Zig 0.17.1 toolchain. Desktop builds require the pinned wgpu-native SDK:

```sh
python tools/wgpu/install_wgpu.py --output .deps/wgpu-native
```

Windows x64 SDL3 is provisioned by the build as appropriate; on Linux/macOS install SDL3 and native dependencies as described in the release workflow. Linux may require X11/Wayland, audio and Vulkan development libraries; for private SDL prefixes pass `--search-prefix /opt/sdl3`. Python is used by development tooling, not required to execute the embedded Python starter. Rust is needed for Rapier package builds only. Do not assume a build on one platform validates all others.

## See also

- [Readme](README.md)

## Source reference

- [build.zig.zon](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build.zig.zon)
- [build/modules.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build/modules.zig)
- [.github/workflows/release.yml](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/.github/workflows/release.yml)
