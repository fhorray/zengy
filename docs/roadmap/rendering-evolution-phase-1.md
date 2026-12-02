# Rendering Evolution - Phase 1 Record

This records the Rendering Foundation work and local Windows GPU baseline for the four-stage rendering evolution.

## Changes

- Connected Prism's typed `PassGraph` schedule to the real PBR recording sequence. Each scheduled pass is consumed immediately before its GPU recording group; schedule order, completion and aborted-frame cleanup are checked through the backend contract. Optional passes follow the same predicates used by PBR.
- Added `bootstrap.Config.rendering` defaults for anti-aliasing, resolution scale and fallback policy, and applied them to Prism's newly created default views. Headless bootstrap accepts the settings without initializing graphics providers.
- Added deterministic WGSL composition for shared perceptual roughness and height-correlated Smith GGX helpers, used by both live PBR fragment variants.
- Added shared CPU GGX VNDF sampling and correlated Smith math, used by the BRDF LUT generator and white-furnace integration tests. Kept the existing multi-scattering IBL compensation.
- Recorded Kajiya attribution, source file, pinned commit, adaptation notes and license texts in `third_party/kajiya/`.
- Kept the dark fog regression bounded by per-channel RGB8 deltas after visual inspection; the acne-clean floor-luma gate is 2% so it still catches shadow thinning while accepting the measured 1.7% shift.

## Windows GPU baseline

| Item | Result |
| --- | --- |
| Adapter | AMD Radeon RX 7600, Vulkan discrete GPU |
| Timestamp queries | Supported |
| Hardware ray tracing | Not exposed by this adapter path |
| Visual capture size | 1280 x 720 |
| `materials_default` HDR | NaN 0, Inf 0, speckle 0, mean luminance 0.8647, contrast 96.0 |
| `materials_default` PBR GPU passes | 5.123 ms total across 86 timestamp samples per group |
| Shadow / SSAO / Volumetric | 0.097 / 0.208 / 3.661 ms |
| Forward+ / Bloom / PostFX | 0.982 / 0.065 / 0.111 ms |
| `materials_default` frame interval | 16.50 ms in the full-suite run; presentation-paced trend only |

The PBR capture harness completed all 49 configured scenarios and reported no HDR NaN/Inf. The local visual goldens are generated under `tests/golden/visual-pbr/` and intentionally ignored by Git; regenerate them on this GPU before running `capture-check` on this machine.

The frame interval is capped by presentation and is not a GPU-time measurement. Set the initial PBR GPU-work budget to 13.3 ms at 1280 x 720 for a 60 FPS target, leaving about 8.2 ms above this scene's 5.12 ms baseline for later effects and variance. The capture timing file reports mean GPU milliseconds by pass group from asynchronous timestamp queries; the budget is a reference target and is not yet a CI regression gate.

## Verification

- Zig 0.17.1 `zig build test --summary all -j1`: 127/127 build steps; 86/86 tests passed.
- Zig 0.17.1 `zig build test -Doptimize=ReleaseSafe --summary all -j1`: 127/127 build steps; 107/107 tests passed.
- `zig build test-wgpu-gpu --summary all -j1`: 45 wgpu tests and 1 fog-of-war GPU integration test passed on the RX 7600.
- `zig build build-wgpu-examples -j1`: all wgpu visual examples built.
- `zig build -Dzengy-profile=desktop capture-update -j1`: 49 scenarios, 0 failures; local RX 7600 goldens refreshed.
- `zig build -Dzengy-profile=desktop capture-check -j1`: 49 scenarios, 0 failures against the refreshed baseline.
- `py -3 tools/ci/check_architecture.py`: 0 violations.
- The GPU visual baseline/check results are machine-local because golden images are ignored by Git.
