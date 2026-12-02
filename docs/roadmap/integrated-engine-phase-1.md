# Integrated Engine Architecture — Phase 1 Record

This records the Phase 1 source inventory and baseline for the transition described in the integrated engine roadmap.

## Source and baseline

- Base branch: `feat/prism-helios-v2`
- Base commit: `7402af9` (`feat(editor): add zengy-editor MVP with hierarchy, inspector and undoable transform edits`)
- Work branch: `refac/integrated-engine-architecture`
- Repository was clean before implementation.
- Zig: `0.17.1`, matching `build.zig.zon` and `AGENTS.md`.
- SDL3: provider is `src/platform/backends/sdl3`; the bundled Windows runtime is pinned to 3.4.20 in `build.zig.zon` and `third_party/sdl3/zengy.toml`. Linux builds link the system SDL3; no system SDL3 version/library was present in this environment.
- wgpu-native: pinned SDK release is v27.0.4.1 in `tools/wgpu/install_wgpu.py`; the SDK root defaults to `.deps/wgpu-native`. The header was absent at baseline and the verified SDK was installed later for desktop source/build checks.
- Other pinned native/dependency inputs: `z_toml` 0.4.1, `lookout` 0.7.4, `yyjson` commit `be9bd74`, Lua 5.4.7, and `zaudio` 0.11.0-dev with miniaudio, as declared in `build.zig.zon` and package manifests.
- Baseline `zig build test --summary all` and `zig build run-headless` could not configure because Zig's package fetcher returned `HttpConnectionClosing` for the pinned `z_toml`, `lookout`, `yyjson`, `lua_c`, and `zaudio` dependencies. No baseline test or headless output was produced. This is an environment fetch failure, not a source diagnostic.
- No gameplay, graphics algorithm, serialized component, C ABI header, or ABI identifier is changed in Phase 1. The C extension ABI remains major version 1 as declared in `include/engine_extension.h`.

## Existing build and runtime inventory

`build/modules.zig` is already the single module graph used by examples, tools, apps, and tests. At the base revision it declared 43 `b.addModule` SDK/provider/source modules and 118 direct module imports. The package classification and CLI names are maintained in `packages/README.md` and `tools/cli/catalog.zig`; categories and capability IDs are listed in the package catalog.

The default bundle in `src/bootstrap/default_modules.zig` registers the built-in modules: window, graphics, UI core, assets, scene, scripting host, TOML, JSON, camera, input, input haptics, state, and audio. The visual 3D example instead registered six modules directly: SDL3 window, wgpu graphics, draw 2D, GPU 3D, camera, and 3D render. The headless ECS example imports only `engine` and runs a 1,000-entity simulation for ten frames.

At the base revision, a repository search found 328 explicit `registerModule` calls, 160 dynamic service lookup/provider/owner references, 102 resource insertions, and 29 direct `scheduler.addSystem` registrations across packages, apps, and examples. These counts are source indicators, not runtime performance measurements. Build target wiring and package owners are recorded in `build/modules.zig`, `build/examples.zig`, `build/apps.zig`, `build/tests.zig`, and the package READMEs.

There are no `zengy.toml` or `engine.package.toml` manifests under `packages/` at this revision. External dependency versions and hashes are pinned in `build.zig.zon`; SDL3 package provisioning is documented in `third_party/sdl3/README.md` and `third_party/sdl3/zengy.toml`.

## Phase 1 result

- `src/zengy.zig` and `src/zengy_headless.zig` re-export the existing desktop/headless module sets without redefining public component or core types.
- `src/bootstrap/runtime.zig` supplies headless and desktop composition, with build profile validation before registration.
- `src/engine.zig` remains the legacy headless facade.
- `examples/visual-3d` is the single-import pilot and uses the shared desktop bootstrap; its rendering algorithm is unchanged.
- `examples/headless-ecs` remains on the engine-only path as the GPU independence control.
- `docs/api/integrated-sdk.md` documents usage and the profile build option.

## Verification

- `zig build test --summary all`: passed, 118/118 build steps succeeded. The first uncached run executed 239 tests successfully; subsequent cached runs also compiled the new facade and bootstrap tests (3/3 passed before the final no-native-provider wiring adjustment, then 1/1 uncached plus all cached steps passed).
- `zig build run-headless`: passed; output remained `entities=1000, frames=10`.
- `python3 tools/ci/check_architecture.py`: 0 violations.
- `python3 tools/ci/check_architecture.py --self-test`: all 19 guard cases passed.
- `zig fmt --check` and `git diff --check`: passed.
- The visual pilot build was attempted with the pinned wgpu-native SDK installed, but this machine has no SDL3 shared library. Linking stopped at `unable to find dynamic system library "SDL3"`; no visual runtime or hardware regression capture was available.

The Zig package fetcher in this environment returned `HttpConnectionClosing` for GitHub package URLs. To run the passing headless suite, temporary local dependency paths were used under `.zig-cache`; the `lookout` path helper was supplied by a temporary API-compatible fixture because its package transitives could not be fetched. These paths and fixtures are not part of the branch and the repository's pinned dependency manifest remains unchanged.
