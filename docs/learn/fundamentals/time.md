# Time

Move at the same rate at different frame rates.

Use `ctx.deltaSeconds()` for presentation/frame updates and `ctx.fixedDeltaSeconds()` in fixed simulation. Multiply speeds (units per second) by elapsed seconds. Use `zengy.core.Timer` for a cooldown; tick it, inspect `finished()` or `justFinished()` and reset when appropriate. `ClockRegistry.getOrCreate` provides named clocks with independent pause and scaling. A paused clock is not automatically a pause of every system; explicitly gate gameplay where required.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/core/time.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/time.zig)
- [src/core/scheduler.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/scheduler.zig)
