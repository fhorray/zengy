# Project structure

The current `new` command creates:

```text
my-game/
├── game.toml
├── scripts/main.py
├── typings/zengy/__init__.pyi
├── typings/zengy/input.pyi
├── typings/zengy/Key.pyi
└── pyrightconfig.json
```

`game.toml` sets title, dimensions, mode, entry script and optional native libraries. `scripts/` is your gameplay code; the typings files provide editor completion, not a separate Python installation. When installing native packages, the CLI may create `packages/`, `third_party/` and `.zengy/cache/` or `.zengy/plugins/`. The latter contains executable native libraries. Keep your source and configuration in version control; treat build/cache outputs as generated, and keep any required package references reproducible.

You may create an `assets/` directory yourself; it is a convention, not a generated directory or automatic importer. Do not assume changes are hot-reloaded. Run the game from its root so relative paths resolve correctly.

A future generic template may generate different files. Its selection is based on `-t`/`--template`, not programming language. Follow an external scripting package's own instructions to create its files and register its runtime.

## See also

- [Project Configuration](../cli/project-configuration.md)
- [Development Workflow](development-workflow.md)

## Source reference

- [tools/cli/project.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/project.zig)
- [tools/cli/install.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/install.zig)
