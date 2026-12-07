# Zengy packages

See the [public package catalog](https://github.com/zengyengine/website/blob/refac/documentation-migration/content/docs/packages/official/README.md) for availability and setup. This directory contains optional integrations maintained alongside the engine; not every directory is a standalone CLI-installable package.

| Public name | Source directory | Role |
|---|---|---|
| navigation | navigation | Optional Recast/Detour provider and agent steering |
| `physics-jolt` | `physics/jolt` | Optional native solver |
| `scripting-python` | `scripting/python` | Embedded runtime |
| `ui-markup` | `ui/markup` | Optional UI frontend |
| `remote` | `remote` | Development inspection |

## Module classification

This table is consumed by `tools/ci/check_architecture.py`. Keep it synchronized with the public build module declarations.

| Module | Class | Catalog name |
|---|---|---|
| `animation` | sdk | |
| `character` | sdk | |
| `engine` | sdk | |
| `physics` | sdk | |
| `zengy` | sdk | |
| `zengy_testing` | sdk | |
| `scene` | sdk | |
| `ui_core` | sdk | |
| `scripting_host` | sdk | |
| `dev_tools` | sdk | |
| `picking` | sdk | |
| `log` | sdk | |
| `window` | sdk | |
| `graphics` | sdk | |
