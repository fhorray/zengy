# Package development commands

The current static Zig workflow uses a technical `plugin` subcommand, not a separate public ecosystem.

```sh
zengy plugin new community.health my-health
zengy plugin add-engine /path/to/zengy my-health
zengy plugin validate my-health/zengy.plugin.toml
zengy plugin info my-health/zengy.plugin.toml
zengy plugin build my-health
zengy plugin test my-health
zengy plugin list .
```

From a Zig consumer, `zengy plugin install health ./my-health .` adds a named dependency to `build.zig.zon`; wire the module in `build.zig` explicitly. `zengy plugin remove health .` removes that dependency, not the source imports. Git sources use `git+https://...`. Remote dependency installation delegates to `zig fetch --save-exact`. These commands are for authoring/advanced use, not the default game tutorial.

## See also

- [Readme](README.md)

## Source reference

- [tools/cli/plugin_commands.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/plugin_commands.zig)
- [tools/cli/plugin_manifest.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/plugin_manifest.zig)
