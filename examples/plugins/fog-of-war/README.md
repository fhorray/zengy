# Fog of War plugin example

`plugin.zig` registers an owner-scoped Prism hook at `after_tonemap`. The WGSL full-screen pass leaves a revealed center area bright and alpha-blends a dark mask over the outside. The sample is included in `run-visual-prism`, so the effect runs in the production PBR command recorder.

This is a renderer integration proof, not an occlusion or map-visibility algorithm. A game supplies its own visibility data and can replace the fragment calculation while keeping the Prism hook lifecycle.

The plugin owns its shader module, pipeline layout, and render pipeline. Shutdown releases them before Prism and the graphics provider stop. If the provider replaces the GPU device, the plugin drops stale handles without calling the old device context; that device owns cleanup for handles created through it. Recovery from device loss while the provider retains the same context is not implemented.

Run `zig build test-wgpu-gpu -Doptimize=ReleaseSafe --summary all` on a real wgpu adapter. The primary GPU gate includes the example-rooted test, which checks the visible/obscured pixel difference and plugin shutdown cleanup. To run only this test, use `zig build test-fog-of-war-gpu -Doptimize=ReleaseSafe --summary all`.
