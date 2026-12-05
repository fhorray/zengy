# Zengy documentation

Choose the path that fits your goal. You do not need to compile the engine repository to use a compatible prebuilt runtime.

| Path | Start here |
| --- | --- |
| Build a game | [Getting started](getting-started/README.md), then [Learn](learn/README.md) |
| Find a command | [CLI](cli/README.md) |
| Extend your game | [Packages](packages/README.md) |
| Explore working examples | [Examples](examples/README.md) |
| Look up Zig APIs | [API reference](reference/README.md) |
| Contribute to the project | [Contributing](contributing/README.md) |

## Version and availability

Source baseline: `1ca549efea4f577a7674b0d8fa34eb70ef8459d5`, branch `feat/physics`, manifest version 0.3.0. Documentation is source-reviewed, not execution-certified. The minimum Zig version declared by this checkout is 0.17.1. A released binary and installed native package must target compatible SDK/ABI revisions.

- **Current:** present in the inspected source.
- **Provider-dependent:** a contract exists, but the chosen provider determines availability.
- **Partial:** a subset or demonstration exists; do not infer production completeness.
- **Proposed:** not available in this checkout. In particular `zeng`, `-t`/`--template`, and unified package operations are the intended future UX. The existing binary is `zengy`.

Use the Zig SDK for full engine access. Script pages document their specific supported APIs, not a promise of parity. This manual is for users and contributors; historical ADRs, internal plans and audits are not part of the public documentation tree.
