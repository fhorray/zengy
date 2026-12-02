# Releasing, CI/CD & Distribution (`zengy`)

## 1. CLI scope

The `zengy` CLI (`tools/cli/main.zig`) manages script projects and native plugins:
- `zengy new <name>` scaffolds a `game.toml` project with a Python starter script and typings.
- `zengy run` launches the sibling `zengy-runtime` executable, falling back to `PATH`.
- `zengy install` installs native plugins declared by the project.
- `zengy add <plugin>` accepts official native plugins, GitHub repositories, URLs, and local paths.
- `zengy doctor`, `packages`, and `test-scenario` diagnose the SDK and run a deterministic UI scenario.
- `zengy list-official` lists native plugin packages and legacy aliases for integrated SDK features.

The CLI does not yet implement `build`, `test`, `editor`, or `export`; its unknown-command help identifies these as planned. Distribution is handled via GitHub Actions and GitHub Releases (`.github/workflows/release.yml`).

## 2. CI Workflows (`.github/workflows/ci.yml` & `fuzz.yml`)

Every push to `main`, `feat/**`, `fix/**` and every Pull Request to `main` automatically runs:
1. `zig build test` in `Debug` and `ReleaseSafe`
2. `zig build run-headless` and `zig build run-cli`
3. `zig build -Dtarget=x86_64-windows` cross-compilation of all visual & headless binaries
4. `sanitize` — ThreadSanitizer (TSan) verification on parallel scheduler tests
5. `bench` — `tools/ci/check_bench.sh` regression guard against `docs/benchmarks-baseline.md`
6. `gpu-smoke` — headless Vulkan (`lavapipe` + `SDL_VIDEODRIVER=offscreen`) smoke run of visual demos

Additionally, `.github/workflows/fuzz.yml` runs nightly scaled fuzzing (ECS reference model, cooked prefab mutations, and randomized parallel schedules).

## 3. Merging to `main` & Publishing a Release

### Step 1 — Merge your feature branch into `main`

Using GitHub CLI (`gh`):

```bash
gh pr create --base main --head feat/default-plugins-and-scripting --title "feat: visual runtime (D1-D5), PocketPy, and Phase E 3D" --fill
gh pr merge --merge
```

Or locally with Git:

```bash
git checkout main
git pull origin main
git merge --no-ff feat/default-plugins-and-scripting
git push origin main
```

### Step 2 — Trigger a Release Build

Push a semantic version tag (`v*`), which triggers [`.github/workflows/release.yml`](../.github/workflows/release.yml):

```bash
git tag v0.1.0
git push origin v0.1.0
```

Or trigger manually from GitHub Actions (`Run workflow`) / `gh workflow run release.yml -f tag=v0.1.0`.

The release workflow builds `ReleaseSafe` archives for:
- `zengy-<tag>-x86_64-windows.zip` (`zengy`, `zengy-runtime`, SDL3 and wgpu-native runtime libraries, C ABI header, README, and engine/SDL3/wgpu-native license notices).
- `zengy-<tag>-x86_64-linux.tar.gz` (`zengy`, `zengy-runtime`, SDL3 and wgpu-native runtime libraries, C ABI header, README, and engine/SDL3/wgpu-native license notices).
- `zengy-<tag>-arm64-macos.tar.gz` (`zengy`, `zengy-runtime`, SDL3 and wgpu-native runtime libraries, C ABI header, README, and engine/SDL3/wgpu-native license notices).

Each native runtime archive is extracted into a temporary directory and smoke-tested with `zengy doctor` and a headless `game.toml` project before release publication. The Linux bundle still relies on common platform libraries (X11/Wayland, audio, and graphics drivers) supplied by the host operating system.

and publishes them to **GitHub Releases**, where end users can download and extract the archive directly.
