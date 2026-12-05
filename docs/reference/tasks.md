# Async tasks

**Namespace:** `zengy.tasks`, `zengy.TaskPool`

`TaskPool.init(allocator, io, config) !TaskPool`, `startWorkers`, `submit`, `submitOwned`, `createGroup`, `cancelGroup`, `cancelAndWaitGroup`, `waitIdle`, `runOne`, `runPending`, `shutdown`, `deinit`. Compute/I/O classes, priorities, cancellation tokens and typed handles are available. Worker inputs must be owned/immutable; publish world mutations on the host. Cancellation is cooperative; join a group before freeing captured data. Avoid deadlock by not waiting on yourself.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/tasks.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/tasks.zig)
