# Package structure

Organize distribution and runtime integration.

A typical package has `build.zig`, `build.zig.zon`, `src/root.zig` (or the module root you declare), tests and a README. The current author CLI scaffolds `zengy.plugin.toml` for metadata. Sections include `[plugin]`, `[compatibility]`, `[entrypoints]`, `[features]`, `[provides]`. `build.zig.zon` owns Zig dependencies; `zengy.toml` is a separate optional provisioning format. Do not confuse these manifests or introduce a new file format in documentation without implementing it. Pure libraries may omit plugin entrypoints.

## See also

- [Readme](README.md)
- [Using Packages](../using-packages.md)

## Source reference

- [tools/cli/plugin_manifest.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/plugin_manifest.zig)
- [tools/cli/pkg_manifest.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/pkg_manifest.zig)
