# Events

Communicate a gameplay occurrence without directly coupling systems.

Use `EventBus` for named queued events (`EventEnvelope`), and `ObserverRegistry` for typed immediate notifications. `CommandBuffer.emit` queues an event along with deferred world changes. A listener registers with an owner ID and must be revoked at teardown. The bus is bounded and has an overflow policy; do not assume it is an unbounded reliable log. A typed `MessageQueue(T)` is another option for buffered messages with independent readers. For example, publish a player-damaged event, then have UI and audio consume it independently.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/core/events.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/events.zig)
- [src/core/commands.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/commands.zig)
- [src/core/observers.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/observers.zig)
