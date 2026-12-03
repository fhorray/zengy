# Async Tasks and Parallel Queries

The core task service runs independent CPU and I/O jobs outside ECS systems. Each pool has one
bounded priority queue and a configured maximum number of in-flight tasks. `TaskClass` labels work
as `.compute` or `.io`; both classes share the same worker budget so one workload cannot multiply
the configured concurrency.

Tasks receive a copied context, a cooperative `CancellationToken`, and the pool's `std.Io`. They
return typed results to the caller. A worker should not mutate the `World`; consume its result and
apply ECS changes at a scheduler-safe point.

```zig
const engine = @import("engine");
const std = @import("std");

fn loadChunk(path: []const u8, token: engine.CancellationToken, io: std.Io) anyerror!ChunkData {
    if (token.isCancelled()) return error.Canceled;
    return try decodeChunk(io, path);
}

var threaded = std.Io.Threaded.init(allocator, .{ .async_limit = .limited(4) });
defer threaded.deinit();
var tasks = try engine.TaskPool.init(allocator, threaded.io(), .{
    .worker_count = 4,
    .queue_capacity = 128,
});
defer tasks.deinit();
try tasks.startWorkers();

const chunk_path: []const u8 = "world/chunk-4.bin";
var task = try tasks.submit(ChunkData, chunk_path, loadChunk, .{
    .class = .io,
    .priority = .high,
}, null);
defer task.deinit() catch {}; // Handles should normally be released after completion.
try task.wait();
const chunk = try task.take();
```

## Scheduling, cancellation, and lifetime

- Higher priorities are dispatched first. Equal priority tasks preserve submission order.
- `queue_capacity` bounds waiting tasks; submissions fail with `error.QueueFull` when full.
- `TaskGroup` identifiers let callers request cooperative cancellation for related tasks.
- A task is canceled before execution if its token was already canceled. Running callbacks must
  poll the token and return `error.Canceled` to stop cooperatively.
- `shutdown(.drain)` stops submissions and waits for queued and active work. Use
  `shutdown(.cancel_pending)` to cancel queued work before joining active tasks.
- Call `TaskHandle.deinit()` after a task reaches a terminal state to release its stored result.
  Handles are unique values; do not copy and independently release the same handle.
- `submit` accepts an optional typed result destructor. Pass one when results can own allocations
  and the pool must clean up outputs that callers do not take.
- Keep the `TaskPool` at a stable address after `startWorkers()`. Deinitialize it before the
  `std.Io` executor it uses.

For deterministic tests, set `worker_count = 0`. The pool then runs no background jobs; use
`runOne()` or `runPending()` to execute tasks on the calling thread in priority/FIFO order. A
handle's `wait()` also drives the manual executor until that task completes.

## Parallel query batches

`Query.parIter` snapshots matching rows on the caller thread, then submits disjoint row ranges to
the same bounded pool. `chunk_size` controls task granularity; callbacks can use `Row.write(T)` to
change their assigned entity's components. The query must remain active until `parIter` returns,
and its context must be safe to share among workers.

```zig
var query = try world.query(.{ .write = .{ Position } });
defer query.deinit();
try query.parIter(&tasks, allocator, 256, .{ .dt = dt }, moveOneChunk);
```

Structural world changes remain blocked while the query is active. Use the returned task result
pattern when background work needs to prepare data for later ECS insertion.

## Benchmark

`benchmarks/task_pool.zig` compares the deterministic manual executor and a four-worker pool for
10,000 tiny jobs and 128 jobs with 100,000 integer steps each. On one local ReleaseFast run, the
medians were about 217 ms / 662 ms for tiny tasks and 27 ms / 20 ms for the compute workload.
These are machine-specific measurements; they show that parallel dispatch overhead outweighs work
for very small jobs, while coarser compute jobs can benefit. Re-run with the target machine and
workload before choosing chunk sizes.

Run the focused benchmark without the rest of the optional package suite:

```sh
zig build-exe --dep engine -Mroot=benchmarks/task_pool.zig \
  -Mengine=src/engine.zig -O ReleaseFast -femit-bin=/tmp/zengy-task-pool-bench
/tmp/zengy-task-pool-bench
```
