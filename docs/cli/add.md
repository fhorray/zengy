# zengy add

```sh
zengy add physics-jolt
zengy add owner/repository@v1.0.0
zengy add ./my-native-package
```
The last two are syntax examples, not real package recommendations. Official names are `physics-jolt` and `physics-rapier`. GitHub URLs, owner/repository with optional tag and relative local paths are accepted. The installer downloads or clones source, builds native code when required, and copies shared libraries to `.zengy/plugins/`. It requires a compatible SDK dependency, Zig and source-specific tools; Rapier needs Rust. Only install code you trust.

For development against a matching checkout, `zengy add --fork=/path/to/zengy physics-jolt` is an available option (as is `ZENGY_FORK`). `--ref=<branch>`/`ZENGY_REF` selects official source ref for `add`; default is main, not automatically the CLI release. Official solver manifests currently refer to `../../..` for the SDK; a plain game directory does not automatically contain that SDK. Do not assume the no-fork installation works on a clean machine. A cached Git clone can also reuse the wrong revision; verify the checked-out commit.

The command does not persist the package spec to `game.toml`, does not wire arbitrary static Zig modules, and does not provide a registry search or a lockfile. Static Zig extensions use the author commands for now.

## See also

- [Readme](README.md)

## Source reference

- [tools/cli/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/main.zig)
- [tools/cli/install.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/install.zig)
- [packages/physics/jolt/build.zig.zon](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/physics/jolt/build.zig.zon)
