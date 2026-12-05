# Community packages

Community packages may be published in independent Git repositories. There is no central package registry or search service in the current CLI. A trusted native package can be installed from `owner/repository@tag` or a local directory; static Zig packages follow their author instructions. Names in tutorials such as inventory or navigation are examples, not published catalog entries. Check the package license, platform support, engine revision and tests before using it.

## See also

- [Compatibility](compatibility.md)
- [Readme](../creating/README.md)

## Source reference

- [tools/cli/install.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/install.zig)
- [tools/cli/plugin_commands.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/plugin_commands.zig)
