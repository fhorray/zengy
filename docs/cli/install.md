# zengy install

```sh
zengy install
```
Alias: `zengy i`. Reads `[game].plugins` from `game.toml` and sends each entry to the native package installer. An empty list is a no-op. `--fork=<checkout>` can select a local engine. Unlike `add`, this command does not parse `--ref` in the inspected implementation.

The same `plugins` list is also interpreted by runtime as explicit shared-library paths; install specs that are not library paths are ignored by that runtime, which auto-discovers `.zengy/plugins/`. Conversely, an explicit library path is not a reliable install spec. Treat this as a current manifest limitation, not a unified dependency model. Keep reproducible installation instructions with your project and do not rely on `install` alone to restore everything.

## See also

- [Readme](README.md)

## Source reference

- [tools/cli/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/main.zig)
- [tools/cli/install.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/install.zig)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
