# zengy test-scenario

```sh
zengy test-scenario
```
Runs the CLI's built-in deterministic UI scenario and prints JSON including scenario name, ticks, entity count and framebuffer hash. It is not a general test runner for an arbitrary project file. Use the Zig testing SDK for custom scenario tests. `build`, `test`, `export` and `editor` are not implemented as game CLI commands.

## See also

- [Readme](README.md)

## Source reference

- [tools/cli/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/main.zig)
- [src/testing/test_driver.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/testing/test_driver.zig)
