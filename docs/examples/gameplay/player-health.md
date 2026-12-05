# Player health

> **Availability:** SDK / headless

Run `zig build run-gameplay-plugins`. The attributes example registers a component and exposes `applyDamage`. Spawn an entity with attributes, call the damage function, then assert the resulting value. Add a game-owned death condition; do not assume a damage framework exists in the engine. Use tests to cover missing entities and boundaries.

## See also

- [Readme](../README.md)

## Source reference

- [examples/gameplay-plugins/plugins.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/gameplay-plugins/plugins.zig)
- [examples/gameplay-plugins/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/gameplay-plugins/main.zig)
