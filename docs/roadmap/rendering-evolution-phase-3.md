# Rendering Evolution - Phase 3 Record

This records the atmosphere and cinematic post-processing work, including the Plume controls used by the visual showcase.

## Changes

- Added a CPU-integrated physical atmosphere sky with Rayleigh, Mie, and ozone scattering. The generated environment is shared by visible sky rendering and IBL, with sun-disk energy excluded from SH integration.
- Added time-sliced physical-atmosphere IBL rebuilds that use the existing incremental budget and cache invalidation path.
- Added opt-in motion blur from temporal motion vectors and depth of field from the camera depth buffer. Both effects allocate their intermediate targets lazily, run after TAA, and report separate GPU timing categories.
- Extended the Prism pass graph with optional motion-blur and depth-of-field passes and dependencies.
- Added capture scenarios for physical atmosphere, moving-camera motion blur, and depth of field.
- Replaced the PBR showcase's rendering hotkeys with a hideable Plume panel. It exposes tonemapping, sky presets, existing rendering toggles, atmosphere and post-processing parameters, camera presets, and effect-test framing. F1 toggles the panel; WASD/QE and RMB camera navigation continue to work while it is open.
- Added Kajiya source attribution and porting notes for the atmosphere work.

## Windows GPU validation

| Item | Result |
| --- | --- |
| Adapter | AMD Radeon RX 7600, Vulkan via wgpu-native |
| Visual capture size | 1280 x 720 |
| Physical atmosphere capture | Matched its refreshed golden; HDR output had no NaN/Inf |
| Motion blur capture | Matched its refreshed golden; 0.1615 ms average over 85 GPU timestamp samples |
| Depth-of-field capture | Matched its refreshed golden; 0.1292 ms average over 86 GPU timestamp samples |

The GPU measurements are local to this adapter and scene. They are not performance guarantees for other vendors or hardware.

## Verification

- Zig 0.17.1 `zig build test --summary all -j1`: 85/85 tests passed.
- Zig 0.17.1 `zig build test -Doptimize=ReleaseSafe --summary all -j1`: 87/87 tests passed.
- Zig 0.17.1 `zig build test-wgpu-gpu --summary all -j1`: 46/46 GPU tests passed on the RX 7600.
- Zig 0.17.1 `zig build build-wgpu-examples -Dzengy-profile=desktop --summary all -j1`: all 38 build steps succeeded.
- `py -3 tools/ci/check_architecture.py`: 0 violations.
- Visual capture goldens are machine-local and ignored by Git.
