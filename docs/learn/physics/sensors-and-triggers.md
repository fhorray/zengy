# Sensors and triggers

Represent a non-solid region such as a pickup zone.

The `Sensor` component and `SensorEntered`/`SensorExited` contracts allow a provider to report overlap without physical response. Neither official solver currently advertises sensors. The reference backend demonstrates the contract in headless scenes. Until a production provider implements it, use a game-owned spatial test for simple trigger regions. Track previous/current membership to emit enter and exit only once.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/physics/components.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/components.zig)
- [src/physics/collision/events.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/collision/events.zig)
- [examples/physics/kinematic_and_sensors.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/physics/kinematic_and_sensors.zig)
