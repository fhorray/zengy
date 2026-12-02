# Applications, CLI, Extensions, and Distribution — Phase 5

## Intent and reason

The intent is to make the integrated SDK visible to game developers through one standard
bootstrap, a CLI that installs only real extensions, and release archives that work after
extraction. Before this phase, `zengy add` still copied many SDK namespaces as separate packages,
the runtime omitted the headless bootstrap, and release staging did not provision or ship the
wgpu-native library required by the visual runtime.

The editor application remains out of scope because it was removed at the user's request. Runtime
and script projects are the active application surface for this phase.

## Progress checklist

- [x] The manifest-driven runtime now requests the shared bootstrap for both desktop and
  headless runs. It registers only the selected Lua or Python provider when a script is present.
- [x] The CLI catalog now contains only the independent Jolt and Rapier native solver plugins.
- [x] Legacy names such as `camera`, `input`, `scene`, and `render-3d` remain accepted by
  `zengy add`, but print the corresponding `zengy.*` namespace and do not download or copy a
  duplicate engine package. The CLI explains that `game.toml` `plugins` entries must be library
  paths, and the runtime reports skipped legacy module names.
- [x] `list-official` separates native plugin packages from integrated SDK feature aliases.
- [x] The architecture guard permits public SDK namespaces without CLI catalog entries, while
  preserving catalog path checks for actual installable packages.
- [x] CLI help documents existing commands and identifies `build`, `test`, `editor`, and `export`
  as planned rather than implemented commands.
- [x] `zengy run` searches beside the CLI for `zengy-runtime` before falling back to `PATH`, so
  extracted bundles can launch the runtime from a game project directory.
- [x] Added a focused `zig build runtime` target for building the application without installing
  every example. Linux runtime executables carry an `$ORIGIN` runpath for bundled SDL3/wgpu libraries.
- [x] Release workflow changes provision and stage the pinned wgpu-native runtime library on
  Windows and macOS, and package the Linux CLI/runtime with SDL3 and wgpu-native libraries. All
  runtime release builds explicitly select the desktop SDK profile.
- [x] Linux and macOS release workflows now extract their archives to temporary directories and
  run `zengy doctor` plus a headless `game.toml` smoke project; Windows checks archive contents and
  the runtime's native wgpu dependency.
- [x] Manually smoke-test `zengy new` followed by `zengy run --headless` through the sibling
  runtime, plus headless Python and Lua script projects. A locally staged and extracted Linux
  bundle also ran `zengy doctor` and a headless game without `LD_LIBRARY_PATH`.
- [ ] Execute the full `zig build test --summary all` suite. The attempt in this workspace hit the
  filesystem limit while compiling additional tests; that incomplete run is not counted as a pass.
- [ ] Validate all three release archive jobs on their native CI runners, including Windows runtime
  execution and macOS/Linux dynamic-library loading.
- [ ] Revalidate the C ABI, Zig plugins, and single-VM Lua/Python project flows in the final phase
  matrix; no ABI layout or plugin ownership contract was changed in this phase.

## Verification notes

The architecture guard self-test and repository check pass with zero violations. Zig 0.17.1 was
installed in `/workspace/.tools` because this checkout environment did not include Zig on `PATH`.
Zig dependency resolution required temporary local path overrides because upstream Git fetches
returned `HttpConnectionClosing`; the tracked `build.zig.zon` was restored afterward. The test
build then exhausted the 7.9 GB workspace filesystem while creating output, with 984 MB of existing
`zig-out/bin` artifacts retained. No result from that incomplete full suite is counted as a code
failure or a passing run. The focused builds and runtime smoke checks listed above passed.

The release workflow changes have not yet run on GitHub-hosted Windows, Linux, and macOS runners.
The editor-specific acceptance check is intentionally not applicable while that application is
paused.
