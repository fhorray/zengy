# zengy new

```sh
zengy new my-game
```
Creates `my-game/game.toml`, a Python starter in `scripts/main.py`, three stub files and `pyrightconfig.json`. Use a nonexistent directory: current scaffolding creates/truncates files without an overwrite guard. It takes the project name as its next argument; no template selector exists yet. It does not generate a Zig build project. Future selection will use only `-t` or `--template` to choose a project template; scripting integration is independent and manual.

## See also

- [Readme](README.md)

## Source reference

- [tools/cli/project.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/project.zig)
- [tools/cli/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/main.zig)
