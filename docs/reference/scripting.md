# Scripting host

**Namespace:** `zengy.scripting.host`

`ScriptingHost.registerRuntime(descriptor,vtable)`, `loadScript`, `invokeScript`, `unloadScript`, `destroyRuntime`, `findRuntimeByLanguage`. `ScriptEngineBridge` mediates supported entity/event/log operations. Runtime providers define concrete script bindings; Python and Lua are not equivalent surfaces. Host operations must respect runtime ownership. The CLI remains language-agnostic in the intended UX; external runtimes are manually configured.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/scripting/scripting_host.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scripting/scripting_host.zig)
- [packages/scripting/python/src/scripting_python.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/python/src/scripting_python.zig)
- [packages/scripting/lua/src/scripting_lua.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/lua/src/scripting_lua.zig)
