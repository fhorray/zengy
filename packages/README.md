# Optional integrations

`packages/` contains integrations that can be removed independently from the integrated engine in `src/`.
The canonical application entrypoint is `@import("zengy")`; built-in engine domains are not installable packages.

## Approved package roots

| Public name | Source directory | Role |
|---|---|---|
| `physics-jolt` | [`physics/jolt`](physics/jolt/) | Optional Jolt physics provider |
| `physics-rapier` | [`physics/rapier`](physics/rapier/) | Optional Rapier physics provider |
| `scripting-lua` | [`scripting/lua`](scripting/lua/) | Optional Lua runtime |
| `scripting-python` | [`scripting/python`](scripting/python/) | Optional Python subset runtime |
| `ui-markup` | [`ui/markup`](ui/markup/) | Optional markup frontend for UI |
| `remote` | [`remote`](remote/) | Remote development and inspection |

The architecture checker rejects any other source directory under `packages/`.

## Module classification

This table tracks public `b.addModule` roots in `build/modules.zig`. Most applications should use `zengy`;
the other rows are exposed for legitimate provider, native dependency, or focused test boundaries.

| Module | Class | Catalog name |
|---|---|---|
| `animation` | sdk | |
| `engine` | sdk | |
| `physics` | sdk | |
| `zengy` | sdk | |
| `zengy_testing` | sdk | |

Native dependencies remain isolated behind their providers. `src/core/` never depends on `packages/`.
