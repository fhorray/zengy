# Choose a code editor

Use any editor that handles text files. VS Code is a convenient option. For Zig, install a Zig extension and a ZLS version compatible with your compiler; follow [ZLS documentation](https://zigtools.org/zls/). Open the project directory, not the engine repository unless contributing.

For the current embedded Python starter, use your editor's Python language support. The generated `pyrightconfig.json` points to `typings/`. Refresh stubs from the project root:

```sh
zengy typings
```

This rewrites the generated typings and configuration. Keep custom editor configuration backed up. The embedded module is provided by the game runtime; attempting to run `scripts/main.py` under CPython or install a similarly named pip package is not equivalent to `zengy run`.

External scripting integrations supply their own editor setup. No official visual editor command is implemented in this revision.

## See also

- [Readme](../learn/scripting/README.md)
- [First Game](first-game.md)

## Source reference

- [tools/cli/project.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/project.zig)
