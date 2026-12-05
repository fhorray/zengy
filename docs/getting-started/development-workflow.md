# Development workflow

1. Create a project once, using a new directory.
2. Edit its gameplay files in your code editor.
3. Run `zengy run` from the project root. Stop and rerun after changes.
4. When needed, add a compatible package. Read its setup instructions before running third-party build code.
5. Run `zengy run --headless --ticks 60` for a basic script-runtime smoke check. For Zig gameplay, write unit tests and use the SDK test workflow.

The current CLI does not build a custom Zig game, export a standalone game, run arbitrary project tests or manage every package type through one command. A standalone Zig app has its own build file and run target. That advanced workflow is described separately, so ordinary script users do not need to build the engine itself.

Use Git for your game source. `add` does not automatically save the dependency to `game.toml`; document the exact package ref and compatible engine version until reproducible package restoration is available.

## See also

- [Readme](../cli/README.md)
- [Using Packages](../packages/using-packages.md)
- [Zig Projects](zig-projects.md)

## Source reference

- [tools/cli/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/main.zig)
- [tools/cli/install.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/install.zig)
