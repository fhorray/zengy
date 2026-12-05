# Use packages

Find the package documentation and choose a version compatible with the engine and your project type. For official native solver packages the current CLI uses `zengy add physics-jolt` (see the install limitations). Native libraries are discovered in `.zengy/plugins/`; they are executable code with host privileges. Static Zig packages must be linked into your game's build and integrated through their documented functions or `app.addPlugin`. Pure libraries need no lifecycle registration.

```zig
const inventory = @import("inventory"); // Example external package name
try app.addPlugin(inventory.InventoryPlugin);
```

This is a conceptual consumer fragment, not an available catalog package. A third-party scripting package likewise supplies its own setup, script files and registration steps. Do not expect automatic language configuration. The CLI does not yet have unified dependency persistence or uninstall. Follow the exact author instructions and record versions in your project.

## See also

- [Add](../cli/add.md)
- [Readme](official/README.md)
- [Readme](creating/README.md)

## Source reference

- [tools/cli/install.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/install.zig)
- [tools/cli/plugin_commands.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/plugin_commands.zig)
- [src/core/app.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/app.zig)
