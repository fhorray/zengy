# Packages

A package is a distributable unit of code. It can contain a library, one or more statically composed Zig plugins, a native shared-library integration, a scripting provider, or another reusable feature. A plugin is an integration entrypoint, not a separate package ecosystem.

Use the integrated `zengy` SDK for built-in domains; do not install them one by one. Only the two native physics solvers are in the current CLI's official installable catalog. Other integrations are built with the SDK/runtime or available for explicit composition.

- [Use packages](using-packages.md)
- [Official packages](official/README.md)
- [Community packages](community/README.md)
- [Create packages](creating/README.md)

## Source reference

- [tools/cli/catalog.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/catalog.zig)
- [src/zengy.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/zengy.zig)
