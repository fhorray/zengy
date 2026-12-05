# List packages

```sh
zengy list-official
zengy packages
```
`list-official` lists installable official native solver packages. `packages` prints a diagnostic module/provider graph, not a list of dependencies in your game. `zengy plugin list .` finds local static plugin manifests. None is a community registry search or a unified installed-package inventory. There is no top-level remove command yet.

## See also

- [Readme](README.md)

## Source reference

- [tools/cli/catalog.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/catalog.zig)
- [tools/cli/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/main.zig)
