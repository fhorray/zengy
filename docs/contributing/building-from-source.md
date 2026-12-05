# Build from source

From the repository root, build the CLI with `zig build cli`. Build the native runtime and desktop artifacts with `zig build -Dzengy-profile=desktop -Doptimize=ReleaseSafe` after native setup. The default profile is headless. `zig build -Dwgpu-root=/absolute/sdk/path` selects a different SDK location; keep it compatible with the pinned version. Outputs normally live in `zig-out/`. For a dev invocation, `zig build run-cli -Dcli-cmd=doctor` is available. Use `zig build --help` to inspect available steps/options for the selected build. The current executable is `zengy` and its sibling is `zengy-runtime`. Do not make end users compile the whole repository when a compatible release bundle exists.

## See also

- [Readme](README.md)

## Source reference

- [build/tools.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build/tools.zig)
- [build/modules.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build/modules.zig)
- [build/apps.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build/apps.zig)
