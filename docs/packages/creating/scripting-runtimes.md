# Scripting runtime packages

Integrate a language without teaching the CLI about it.

Use `ScriptingHost.registerRuntime` with a `RuntimeDescriptor` and `RuntimeProviderVTable`; implement loading, invocation and destruction and bridge only supported engine operations. Give users exact manual instructions for installing the package, creating source files, registering the runtime, configuring entrypoints and editor tooling. The stock runner currently chooses only Lua or Python by extension. A new language may need a custom application/host integration; it is not automatically selected by installing a shared library. Never add a language-specific flag to `new` or hard-code community language names into generic template selection.

## See also

- [Readme](README.md)
- [Using Packages](../using-packages.md)

## Source reference

- [src/scripting/scripting_host.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scripting/scripting_host.zig)
- [packages/scripting/lua/src/scripting_lua.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/lua/src/scripting_lua.zig)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
