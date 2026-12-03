# Rendering Evolution - Phase 2 Record

This records the Temporal Rendering implementation and its local Windows GPU validation.

## Changes

- Added stable entity keys to PBR draw submission and retained the last successfully submitted model matrix per visible entity. Motion history is invalidated after failed submissions and resized render targets.
- Added current-minus-previous UV motion output to the PBR and screen-transport fragment paths. The frame's jittered projection and previous per-view view-projection feed motion reconstruction.
- Added per-view TAA resolve with Halton projection jitter, color/depth history ping-pong, depth rejection, 3x3 neighborhood clamp, camera translation/rotation cut detection, and history resets on view invalidation, resize, toggle, or failed frame.
- Inserted Temporal Resolve after volumetric and before exposure/bloom in the executable Prism pass graph. FXAA is skipped when a view selects TAA.
- Added a real-adapter moving-object GPU test and the `gallery_taa_camera_motion` visual capture, which moves the camera, settles, checks two consecutive images, and compares with a local golden. The TAA scenario disables fog to isolate opaque-surface reprojection.
- Added a distinct TAA GPU profiler category so its cost is reported rather than folded into post-processing.

## Windows GPU baseline

| Item | Result |
| --- | --- |
| Adapter | AMD Radeon RX 7600, Vulkan discrete GPU |
| Visual scene | `gallery_taa_camera_motion`, 1280 x 720 |
| HDR validity | NaN 0, Inf 0 |
| TAA resolve | 0.0748 ms average across 86 GPU timestamp samples |
| Forward+ | 1.0565 ms average across 86 GPU timestamp samples |
| Consecutive RGB8 captures | 1.700% pixels changed, max channel delta 149 (scenario tolerance: 2.0%, 160) |
| Golden comparison | 0.000% pixels differed, max channel delta 1 |
| Frame interval | 19.77 ms average in this filtered capture; presentation and asynchronous readback make it a trend only |

The captured images were visually inspected and are stable at the scene scale. The frame-to-frame limit for this TAA camera-motion scene is looser than non-temporal captures because the jittered sample sequence and high-contrast moving-camera settle leave measurable residual pixel changes. The golden is machine-local and ignored by Git, matching the Phase 1 visual-baseline workflow.

## Verification

- Zig 0.17.1 `zig build test --summary all -j1`: 127/127 build steps succeeded; all tests passed.
- Zig 0.17.1 `zig build test -Doptimize=ReleaseSafe --summary all -j1`: 127/127 build steps succeeded; 88/88 tests passed.
- Zig 0.17.1 `zig build test-wgpu-gpu --summary all -j1`: 46/46 WGPU tests and the Fog of War GPU integration test passed on the RX 7600.
- `zig build build-wgpu-examples -Dzengy-profile=desktop -j1`: all WGPU visual examples built.
- `visual-pbr` filtered capture on the RX 7600: `gallery_taa_camera_motion` golden comparison passed, with zero HDR NaN/Inf.
