# Event bus

**Namespace:** `zengy.core.EventBus`, `EventEnvelope`

`subscribe`, `unsubscribe(id)`, `unsubscribeByOwner(owner_id)`, `post(envelope) !void`, `drain() usize`, `pendingCount()`, `subscriptionCount()`. Bounded queue and overflow policy; events can be prepared/committed/discarded by transactional paths. Payload lifetime and owner association matter. Prefer scheduler-managed event posting in parallel systems.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/events.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/events.zig)
