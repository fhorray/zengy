# Rendering Evolution Audit Status

This report records the implementation status of the rendering audit performed against commit `e1609fe` on
`feat/rendering-evolution`.

## Implemented

- Corrected temporal transform snapshots, TAA exposure/depth rejection, motion-vector validity, transport history
  invalidation/sanitization, signed SSR/SSGI deltas, and half-resolution reconstruction.
- Corrected physical atmosphere phase/sun visibility and aligned Helios ambient lighting with the generated sky.
- Made sliced IBL rebuilds retain the latest immutable request instead of repeatedly cancelling in-flight work.
- Reduced optional screen-transport and temporal GPU allocations, released idle targets, and fixed orthographic DOF
  and motion-blur depth handling.
- Added actual per-camera PBR state and independent primary-window viewport composition, with cleanup for inactive
  camera views.
- Added deterministic CPU, headless, and real-adapter GPU regressions for the audit properties and a glass study to
  `visual-pbr`. The study demonstrates alpha-blended dielectric highlights against a checker; the current
  `StandardMaterial` still has no optical transmission or refraction model.
- Versioned the Windows RX 7600/Vulkan visual baseline at 1280x720.

## Pending

### ARCH-01 — Full PBR render-graph execution

The compiled Prism schedule currently dispatches real recording handlers for screen transport, volumetric lighting,
and auto exposure. The remaining PBR recording groups—shadows, depth/SSAO, sky and opaque lighting, TAA, motion blur,
DOF, bloom, and final tonemapping—still execute inline in `PbrRenderer.render`. Move those groups behind graph
handlers so the compiled schedule controls the full PBR command-recording path, then add GPU coverage for disabled
passes and graph failure/fallback behavior across the complete pipeline.

## Verification for this snapshot

- `zig build test --summary all -j1`: 127/127 steps passed.
- `zig build test -Doptimize=ReleaseSafe --summary all -j1`: 127/127 steps and 171/171 tests passed.
- `zig build test-wgpu-gpu --summary all -j1`: 56/56 GPU tests passed on AMD Radeon RX 7600 using Vulkan.
- Windows visual capture: 62/62 scenarios passed; 32 reference PNGs and matching statistics recorded at 1280x720.

