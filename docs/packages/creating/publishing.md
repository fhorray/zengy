# Publishing packages

Distribute an independently versioned package.

Publish a source repository with a clear license, version tag, matching Zig manifest and README. Document supported engine versions, installation path (static or native), requirements, public entrypoint, examples and limitations. Pin external dependencies; avoid floating branches. Test clean installation on every advertised platform. There is no Zengy registry submission command or marketplace yet.

## See also

- [Readme](README.md)
- [Using Packages](../using-packages.md)

## Source reference

- [tools/cli/plugin_commands.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/plugin_commands.zig)
- [tools/cli/install.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/install.zig)
