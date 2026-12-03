# Rendering Evolution - Phase 4 Complete

Phase 4 evolves the existing screen-space reflection and diffuse GI path into a stable, bounded hybrid-light-transport pipeline. It retains Hi-Z traversal, environment and dynamic-GI fallbacks, and does not require hardware ray tracing.

## Delivered

- SSR samples rough reflections with GGX visible-normal (VNDF) sampling, a matching one-sample throughput estimate, per-frame decorrelation, Hi-Z traversal, and confidence-weighted fallback to the existing indirect specular term.
- SSGI samples direct/emissive hit radiance. It subtracts the hit surface's diffuse and specular indirect terms (including the dynamic-GI blend) to avoid feeding IBL, probes, Helios, or a previous screen-space resolve back into the next bounce.
- SSR and SSGI each have independent RGB ping-pong history. Reprojection uses the current motion vector, history is rejected for invalid motion, camera-key changes, depth mismatch, resize, changed transport settings, or failed frame submission, and the read index advances only after a successful submit.
- Temporal RGB history is clamped around the current sample before reuse. Screen-space deltas replace the existing indirect terms by confidence; misses and off-screen rays preserve IBL/probe fallback.
- Half-resolution tracing keeps the Hi-Z pyramid and full-resolution surface guides, temporally accumulates at trace resolution, then reconstructs at output resolution with depth and normal weights. The full-resolution path is the default.
- Existing shadow maps, PCF/PCSS, atlas caching, and contact shadows remain separate from the ray-traced binary shadow-mask denoiser in Kajiya. The latter was not copied because its signal differs from Zengy's filtered shadow-map output; shadow filtering is deterministic and has no temporal shadow history to ghost.
- PBR Plume exposes a half-resolution toggle alongside SSR, SSGI, strength, and ray-budget controls. Visual captures cover rough reflections, static SSGI, camera motion/settling, camera cuts, and full/half resolution comparisons.

## RX 7600 capture results

Captured at 1280x720 on the Windows GPU path, after warm-up:

| Scenario | Screen transport GPU time | Visual result |
| --- | ---: | --- |
| Full-resolution SSR | 1.07 ms | 0 NaN/Inf; 0 isolated speckles |
| Half-resolution SSR | 0.39 ms | 0.223% pixels differ from full resolution; max channel delta 117, localized to stochastic reflection coverage |
| Full-resolution SSGI, 1 ray | 1.60 ms | 0 NaN/Inf; 0 isolated speckles |
| Half-resolution SSGI, 1 ray | 0.53 ms | 0.0036% pixels differ from full resolution; max channel delta 39 |
| SSGI camera motion and settle | — | 0.0005% consecutive-frame pixels differ; max channel delta 31; 0.0206% differ from the static golden, max delta 23 |

GPU timing includes Hi-Z reduction, screen tracing, temporal reuse, and reconstruction. Full and half resolution keep the same hit/fallback policy; half resolution performs reconstruction at edges using normal and depth similarity. Hardware timing will vary by scene, resolution, driver, and adapter.

## Verification

- `zig build test --summary all -j1`: 54/54 tests passed; `zig build test -Doptimize=ReleaseSafe --summary all -j1`: 56/56 passed.
- `zig build build-wgpu-examples -Dzengy-profile=desktop --summary all -j1`: 38/38 steps succeeded.
- Windows RX 7600 visual captures exercised the real WGSL pipelines; the static SSR, SSGI, camera-cut, camera-motion, and full/half-resolution captures reported no NaN/Inf. The motion sequence also passed its consecutive-frame stability check.
- Static and cut captures use reviewed local goldens. Full/half comparisons have explicit per-scene image-difference limits. `tests/golden/` is ignored by git in this repository, so capture references remain local to the development workspace.

## Kajiya adaptation notes

The Kajiya SSGI spatial and temporal shaders are configured for AO-only data. Their RGB radiance filtering assumptions were not copied as-is. Phase 4 reuses their temporal validation/clamping ideas and adapts them to Zengy's RGB transport signal. The FidelityFX ray-traced shadow-mask denoiser was also left out because it consumes a different shadow signal.
