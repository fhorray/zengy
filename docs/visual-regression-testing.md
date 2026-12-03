# Render regression harness

Catches visual regressions that compile cleanly and pass unit tests (speckled silhouettes, washed-out fog,
noisy AO). It renders fixed scenarios of `examples/visual-pbr`, reads the frame back from the GPU, measures it,
and compares it with golden images.

## Running

```sh
zig build capture-check -Dzengy-profile=desktop     # render the scenarios and compare the RX 7600 profile
zig build capture-update -Dzengy-profile=desktop    # render the scenarios and refresh the selected profile
```

Both need a GPU and a window (the demo runs a normal visual loop). Outputs go to `zig-out/capture/`:

| File | Content |
|---|---|
| `<scenario>.png` | Final frame without the 2D overlay (HUD), as displayed |
| `<scenario>.hdr.png` | Scene-linear HDR target, Reinhard preview. NaN pixels are magenta, Inf pixels cyan |
| `<scenario>.stable.png` | Second final frame for scenarios that check frame-to-frame stability |
| `<scenario>.stats.txt` | `key=value` metrics (see below) |
| `<scenario>.diff.png` | Written only on failure: red where the frame differs from the golden |

Environment variables read by the demo: `ZENGY_CAPTURE_DIR` (enables capture mode), `ZENGY_CAPTURE_GOLDEN`
(default `tests/golden/visual-pbr/windows-rx7600`), `ZENGY_CAPTURE_UPDATE=1` (write goldens instead of comparing),
`ZENGY_CAPTURE_FILTER=<text>` (run only scenarios whose name contains the text; with `UPDATE=1` this regenerates just
those goldens, so one golden can change without rewriting the rest).

Golden images and their statistics are versioned per adapter profile. The checked-in `windows-rx7600` profile is
the Windows developer workstation's AMD Radeon RX 7600 baseline; see its `manifest.json` for the recorded provenance.
Create a separate profile directory and pass it through `ZENGY_CAPTURE_GOLDEN` when recording another GPU, backend,
or driver. Do not overwrite a different adapter's baseline. After an intentional rendering change, run
`capture-update`, inspect the PNGs and stats, then commit the refreshed references and update the profile manifest.
CI builds the visual examples but does not run this hardware-specific capture comparison.

## What is checked

Per scenario, after 90 warm-up frames (auto exposure and the IBL cache settle):

1. **Image diff**: a pixel differs when any channel changes by more than 8/255. More than 0.2% differing pixels fails.
2. **NaN / Inf** in the HDR target: any fails.
3. **Speckle count** (isolated pixels brighter than all 8 neighbours by 40 luma): fails above
   `max(1.5 x golden, golden + 50)`. This is the metric for dotted silhouettes and leaked NaN.
4. **Contrast spread** (p95 - p5 luma): fails below 85% of the golden (washed-out frame).
5. **Mean HDR luminance**: fails when more than 25% away from the golden.

Scenarios (`SCENARIOS` in `examples/visual-pbr/main.zig`): gallery, close-up and dark volumetric room with
fog / SSAO / shadows / bloom / FXAA on and off, a dusk sky, and a materials pose with an alpha-masked
double-sided panel and an alpha-blended pane.

`zig build test -Dcapture=true` runs `capture-check` after the unit tests. Every scenario also writes
`<name>.timing.txt` with mean and maximum CPU frame delta (trend only). When the adapter supports timestamp
queries, the file also reports `gpu_<category>_ms` and `gpu_<category>_samples` for each profiled pass category.
Pass entries in the same category are summed per frame before averaging, and asynchronous snapshots are counted
once per rendered frame. GPU categories currently include shadow, SSAO, volumetric, Forward+, bloom and post-FX.

Scenarios may also set `cut` (camera alternates between two poses so the captured frame follows a cut), `nudge` (a caster
moves mid warm-up), `hdri_swap` (identical HDRI at another address), `vol_half` and `bias_gate`. They may also set `max_delta` (largest per-channel difference allowed, to catch ghosts that touch few pixels),
`stability` (a second frame must match the first) and `shake` (camera moves during warm-up, then settles).

Scenarios with `golden_of` own no golden: they must match another scenario within the normal tolerances. They guard
switches that may not change the picture: `*_reuse_depth` (`quality.reuse_depth_prepass`) and
`gallery_dusk_sliced_ibl` (`quality.ibl_rebuild_budget = .sliced`), `*_temporal*` (`fog.volumetric.temporal`),
`*_shadow_prioritize`, `*_shadow_cache` and `*_shadow_adaptive`. `gallery_normal_offset` and `gallery_pcss` change the
picture on purpose and own goldens.

## Reading a failure

Open `<scenario>.diff.png` next to `<scenario>.png`, then the matching `.hdr.png` to tell a post-process problem
(the HDR preview is clean) from a scene problem (the HDR preview shows it too). Toggling the feature's scenario
(`*_fog_off`, `*_ssao_off`, `gallery_aa_off`, ...) isolates the pass: a clean `_off` scenario names the culprit.

## Limits to keep in mind

- **Goldens are tied to the GPU, backend, driver, and resolution that produced them.** Use the matching profile;
  do not compare across adapters. A software Vulkan driver (see `docs/headless-gpu-testing.md`) would give
  a vendor-independent baseline but is not wired up yet.
- The capture size is the window pixel size (1280x720 by default); a different DPI scale fails the size check
  instead of being silently rescaled.
- Auto exposure leaves a delta of about 1/255 between identical runs, hence the per-pixel threshold.
- Frame times are not gated (frame pacing caps them). GPU pass times come from timestamp queries when the adapter supports them and are reported through `dev_tools.FrameProfilerService`; they are useful for profiling and budget setting, but are not currently a capture-check gate.

## Code map

- `src/testing/render_regression.zig` (`testing_sdk.render_regression`): PNG codec (8-bit RGB, zlib), HDR
  statistics, speckle, contrast and high-frequency metrics, image comparison. Pure Zig and provider-agnostic; it works on
  `graphics.CaptureImage`, the capture contract type in `graphics`, so any graphics provider can feed it.
- `graphics_wgpu.requestCapture` / `takeCapture`: read back `final`, `hdr`, or `ssao`.
  `final` is copied from the swapchain after the world renderers and before the 2D overlays, so the capture never
  contains the HUD; `hdr` and `ssao` are offered by the PBR renderer through `FrameInput.offerCapture`.
- `examples/visual-pbr/main.zig`: the scenario runner (`CaptureRunner`).
