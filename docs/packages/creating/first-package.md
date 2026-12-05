# First package

Create a minimal reusable Zig plugin.

From a parent directory, run `zengy plugin new community.health my-health`, then `zengy plugin add-engine /path/to/zengy my-health`. Inspect the generated manifest, source and Zig build files. Use `zengy plugin build my-health` and `zengy plugin test my-health`. A consumer adds the package as a Zig dependency and imports its module; the current CLI does not wire the build automatically. Keep public APIs in the root module and test actual consumer integration.

## See also

- [Readme](README.md)
- [Using Packages](../using-packages.md)

## Source reference

- [tools/cli/plugin_commands.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/plugin_commands.zig)
