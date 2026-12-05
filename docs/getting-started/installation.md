# Install Zengy

## 1. Install Zig

This source revision declares minimum Zig **0.17.1** in `build.zig.zon`. Use the exact version supported by your selected Zengy release; do not assume a newer development snapshot is compatible. Obtain Zig from [ziglang.org/download](https://ziglang.org/download/) or the official release instructions. If the required version is not published there, stop and ask the release maintainer for the tested toolchain; do not substitute a version silently.

### Windows (x64)

Download the Windows x86_64 Zig archive, extract it to a stable directory such as `C:\Tools\zig`, and add the directory containing `zig.exe` to your user PATH using Windows Environment Variables. Open a new terminal.

### Linux (x64) and macOS (Apple silicon)

Download the archive for your operating system and CPU. Extract it into a directory of your choice, for example `$HOME/tools/zig`. Add the directory containing the executable to your shell configuration (`~/.bashrc` or `~/.zshrc` as appropriate):

```sh
export PATH="$HOME/tools/zig:$PATH"
```

Open a new shell and verify:

```sh
zig version
```

## 2. Install the CLI and runtime

Open [Zengy releases](https://github.com/fhorray/zengy/releases). Choose a release that matches this documentation and your platform. The inspected release workflow targets Windows x64 ZIP, Linux x64 TAR.GZ and macOS arm64 TAR.GZ; those are build targets, not proof that a matching release is currently published. The most recent observed published release was v0.1.8 with `zigeng`-named archives; it predates this revision. If no compatible bundle exists, use the contributor source-build guide or wait for the maintainers to publish one.

Extract the **whole** archive, keeping `zengy`, `zengy-runtime` and SDL3/wgpu runtime libraries together. Do not copy only the CLI binary. Add the extracted directory to PATH. On Windows the binaries have `.exe` extensions; on Unix ensure the executables have execute permission. For example:

```sh
export PATH="$HOME/tools/zengy:$PATH"
zengy doctor
```

On Windows, use `where.exe zengy` and `where.exe zig`; on Unix, use `command -v zengy` and `command -v zig` to check which binaries will run. `doctor` currently checks a sample module graph and ABI, not every external tool or driver.

## 3. Additional requirements

A matching desktop bundle should include its native runtime libraries. Host graphics/audio/window libraries and drivers may still be required on Linux. The package installer uses Zig and, for some sources, Git, curl and tar. Rapier additionally needs `cargo` and `rustc`. The embedded Python starter does not require CPython or pip. Do not install a separate graphics SDK merely to use a compatible binary bundle.

## 4. Create a project

```sh
zengy new my-game
cd my-game
zengy run
```

The intended CLI name is `zeng`, but it is not built under that name in this checkout. Use the actual executable supplied by your matching release.

## See also

- [First Game](first-game.md)
- [Troubleshooting](troubleshooting.md)
- [Building From Source](../contributing/building-from-source.md)

## Source reference

- [build.zig.zon](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build.zig.zon)
- [.github/workflows/release.yml](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/.github/workflows/release.yml)
- [build/tools.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build/tools.zig)
