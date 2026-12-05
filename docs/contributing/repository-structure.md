# Repository structure

| Path | Purpose |
| --- | --- |
| `src/core/` | Headless application, ECS and lifecycle contracts |
| `src/` other domains | Integrated engine features |
| `packages/` | Optional source integrations; not all are installable |
| `apps/runtime/` | Manifest-driven runner |
| `tools/cli/` | Project scaffolding, install and diagnostics |
| `build/` | Module, app, example and test composition |
| `examples/` | Demonstrations and integration exercises |
| `tests/` | Fixtures, projects and golden captures |
| `docs/` | Public manuals, reference and contribution guides only |

`src/core/` does not import higher-level packages. The public SDK exposes integrated namespaces; avoid making every internal module an external dependency. The CI architecture checker reads the classification table in `packages/README.md`; keep it synchronized with actual `b.addModule` names.

## See also

- [Readme](README.md)

## Source reference

- [tools/ci/check_architecture.py](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/ci/check_architecture.py)
- [build/modules.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build/modules.zig)
- [src/engine.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/engine.zig)
- [src/zengy.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/zengy.zig)
