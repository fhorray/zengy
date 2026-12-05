# Scripting

Zengy is not tied to one scripting language. The current SDK contains a scripting host and embedded Python/Lua providers. Their exposed functions are smaller than the Zig SDK. A future generic project template does not choose a scripting language; a third-party package must explain how to create its source files, configure its runtime, and register its integration manually.

The current manifest runtime recognizes `.lua` and otherwise selects Python; this is an implementation limitation, not a general external-language selection system. No CLI language-selection option is intended. External providers can implement host contracts, but integration into the prebuilt runner is not automatic. Use their documented entrypoints or a custom Zig application.

## See also

- [Readme](python/README.md)
- [Readme](lua/README.md)
- [Scripting Runtimes](../../packages/creating/scripting-runtimes.md)

## Source reference

- [src/scripting/scripting_host.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scripting/scripting_host.zig)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
