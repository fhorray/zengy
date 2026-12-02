# Hardening, Validation, and Cleanup — Phase 6

## Intent and reason

The intent is to remove transitional code only after proving it has no supported consumers,
validate the integrated SDK and runtime against regressions, and leave the public guidance
consistent with the shipped build profiles. This closes the roadmap's cleanup and test work
that could be verified in this Linux workspace and records platform-dependent acceptance
checks that still need native runners or visual evidence.

## Completed checklist

- [x] Audited legacy imports, wrappers, build modules, and CLI aliases. No public wrapper
  was safe to delete: the `engine` facade, bootstrap modules, and typed input views have
  active consumers. `syncInputSystem` remains a documented source-compatibility function.
- [x] Added a headless-only runtime entrypoint. It shares manifest, plugin, script, and tick
  logic with the desktop runtime while omitting SDL3/wgpu imports and rejecting visual
  manifests with `DesktopManifestUnsupported`.
- [x] Built the runtime in Debug and ReleaseSafe for both `headless` and `desktop` profiles.
  `ldd` on the headless binary shows no SDL3 or wgpu dependency; the desktop binary links
  both providers.
- [x] Smoke-ran one headless tick with each runtime profile. The headless-only binary also
  rejects a visual manifest with a clear rebuild instruction.
- [x] Ran the full repository test target in Debug and ReleaseSafe: **279/279 tests passed
  in each profile** (114/114 build steps).
- [x] Ran the existing `run-bench` ReleaseFast target and collected seven samples for five
  representative microbenchmarks; the broader comparison and the historical despawn
  discrepancy remain open below. The repository's broad benchmark guard also passes.
- [x] Hardened release metadata: prerelease SemVer tags are identified; manual releases must
  select the same tag as the checked-out tag ref; tag and checkout commits must match; all
  platform builds use that validated commit.
- [x] Added seven release metadata unit tests. All pass; Python compilation, release workflow
  YAML parsing, and workflow checkout assertions pass.
- [x] Updated the README, getting-started and API guidance, `AGENTS.md`, and relevant skills
  to recommend `@import("zengy")` and its bootstrap for new apps, distinguish integrated
  SDK namespaces from installable native plugins, and document headless/desktop runtime
  behavior.
- [x] Added ADR-009 for the integrated facade and profiles. Earlier core, lifecycle,
  capability-resolution, and Prism/Helios ADRs now state which decisions remain active or
  were partially superseded.
- [x] The architecture checker reports zero violations; Zig formatting and `git diff
  --check` pass.
- [x] Editor-specific validation is not applicable while `apps/editor` is paused at the
  user's direction.

## Outstanding acceptance checklist

- [ ] Run the release archive jobs on native Linux, Windows, and macOS runners after these
  changes. The local Debug builds do not prove Windows/macOS packaging or native loader
  behavior. The existing Phase 5 report records the earlier extracted Linux archive smoke;
  it does not replace this release-workflow run.
- [ ] Capture and compare 2D, 3D/PBR, Prism/Helios, and Plume output against an established
  visual baseline. No interactive GPU presentation or image baseline was available in this
  workspace. The Phase 4 report's visual comparison, capture, and real-adapter checks remain
  outstanding.
- [ ] Complete native Windows validation and platform-specific input/haptics checks. No
  Windows runner or physical gamepad/haptics device was available here.
- [ ] Record comparable before/after medians and p95 for the full roadmap workload set,
  including frame-time, startup/shutdown, allocation, and artifact size. Seven current
  ReleaseFast samples were collected for selected microbenchmarks: despawn with 400 types
  was 21.8 ns/entity median (29.5 p95), the 8,000-node scene chain was 0.202 ms (0.236 p95),
  `CommandBuffer.apply` was 124.2 ns/entity (138.3 p95), incremental idle propagation was
  0.025 ms (0.046 p95), and four-system scheduler speedup was 1.80x median (1.49–1.99 range).
  The existing baseline is a single noisy run: the 400-type despawn value is about 57% above
  its recorded 13.9 ns/entity, while the scene and command-buffer values are near or better
  than their recorded values. This workspace reports three usable CPU cores; the historical
  scheduler baseline used four, so those speedup figures are not directly comparable. This
  phase did not change ECS or scheduler implementation, but the despawn outlier requires a
  comparable follow-up before claiming performance acceptance.
- [ ] Re-run the final extracted-archive matrix with native plugin load/unload and packaged
  Lua/Python projects; the passing full unit suites and Phase 5 local script smoke tests do
  not prove those flows in each release archive.

## Verification notes

Zig dependency resolution in this workspace could not contact upstream Git servers
(`HttpConnectionClosing`). Build and test commands therefore used temporary local path
overrides to the already fetched dependencies under `.zig-cache/deps`; the tracked
`build.zig.zon` was restored after each command. Test caches and runtime outputs were placed
under `/dev/shm` to avoid exhausting the workspace volume. These environment workarounds do
not alter the repository dependency manifest.

The release metadata tests and architecture check run locally. `actionlint` and a Markdown
linter were not installed. Native release runners, hardware-backed visual checks, visual
captures, and comparable performance baselines were not available, so this report does not
mark those criteria complete.
