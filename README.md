# Zengy

An open-source game engine written in Zig for building games and reusable gameplay packages. Start with a small game, then add the capabilities you need.

## Get started

Install the supported Zig toolchain and a matching Zengy CLI/runtime bundle. Follow the [installation guide](docs/getting-started/installation.md) before running the commands below.

```sh
zengy new my-game
cd my-game
zengy run
```

The current starter is a small 2D script project. The planned public CLI name is `zeng`; the commands in this README use the executable that the documented source revision actually builds. The generic template interface is not implemented yet.

## Make it your own

Zengy exposes an integrated Zig SDK for ECS, scenes, rendering, input, audio, UI, assets and physics contracts. Install a compatible solver package when your game needs physics. Packages can also provide reusable gameplay, tools and integrations; some packages are linked into Zig applications and others are loaded by the runtime.

- [Learn Zengy](docs/learn/README.md)
- [CLI reference](docs/cli/README.md)
- [Packages](docs/packages/README.md)
- [Examples](docs/examples/README.md)
- [API reference](docs/reference/README.md)
- [Contributing](CONTRIBUTING.md)

## Project status

This documentation describes the source revision `1ca549e` (`feat/physics`), whose package manifest declares 0.3.0 and minimum Zig 0.17.1. This is not a claim that a matching public release exists. Older releases may use the former `zigeng` name. See [compatibility](docs/getting-started/installation.md) and the [release page](https://github.com/fhorray/zengy/releases).

Zig applications have the broadest API access today. Embedded Python and Lua expose smaller APIs. Physics features depend on the installed solver; game export and a general-purpose editor are not yet CLI features.

## License

See [LICENSE](LICENSE) for the engine license and individual dependency notices for third-party code.
