# Core API Reference: App, ECS, Scheduler, Commands, Events & Diagnostics

Import the public SDK in any Zig module or executable:

```zig
const engine = @import("engine");
```

---

## 1. `App` (`src/core/app.zig`)

`App` owns and coordinates all core subsystems (`World`, `Scheduler`, `CommandBuffer`, `EventBus`, `ResourceRegistry`, `ServiceRegistry`, `ModuleRegistry`, `TypeRegistry`, `Diagnostics`, and lazy `PluginHost`).

### Lifecycle States (`AppState`)

`created -> configured -> initialized -> running -> stopping -> stopped`

### Configuration (`AppConfig`)

```zig
pub const AppConfig = struct {
    fixed_dt: f64 = 1.0 / 60.0,
    max_fixed_steps: u32 = 8,
    max_frames: ?u64 = null,
    min_frame_ns: u64 = 0,
    event_queue_capacity: usize = 1024,
    event_overflow_policy: OverflowPolicy = .drop_newest,
    log_capacity: usize = 256,
    enable_parallel: bool = false,
    parallel_threads: ?usize = null,
};
```

### Methods

- `App.init(allocator, config) App` — Initializes a headless `App`. Does not allocate UI, GPU, or scripting resources.
- `app.deinit() void` — Shuts down active modules/plugins and frees all subsystem memory.
- `app.registerModule(module) !void` — Registers an optional `Module`.
- `app.registerComponent(comptime T: type) !ComponentTypeId` — Pre-registers a Zig component type.
- `app.addSystem(desc: SystemDescriptor) !void` — Adds a system to a scheduler stage.
- `app.initialize() !void` — Resolves/builds/starts modules, compiles stage schedules, runs `.startup` systems, and drains startup events.
- `app.tick(frame_dt: f64) !void` — Advances one frame (`.pre_update`, `0..max_fixed_steps` of `.fixed_update`, `.update`, `.post_update`, optional `.render_extract`, and event drain).
- `app.run() !void` — Calls `initialize()`, loops `tick()` until `app.quit()` or `config.max_frames`, then calls `shutdown()`.
- `app.shutdown() void` — Runs `.shutdown` stage and stops all modules in reverse topological order.

---

## 2. ECS World & Queries (`src/core/world.zig`)

### Handles & Identity

- `EntityHandle` — Packed 64-bit `(index: u32, generation: u32)` where the top 8 bits of `generation` carry `WorldId.index & 0xFF`. Despawning increments `generation`, so stale handles and handles from another `World` return `false` from `isAlive()` and `null` from `get()`/`getConst()`.
- `EntityGuid` — Persistent `u128` identifier for scene serialization and asset references. Use `world.setGuidNamespace(...)` to scope GUIDs per world/project.
- `WorldId` — Packed 64-bit `(index: u32, generation: u32)` identifying a `World`.

### World Methods

- `world.spawn() !EntityHandle` — Allocates or recycles an entity slot. Fails with `error.MutationDuringActiveQuery` if a `Query` is open or `error.MutationDuringParallelPhase` during parallel execution.
- `world.despawn(entity) !bool` — Visits only pools present via the per-entity membership bitset, removes all components, bumps generation, and recycles the index.
- `world.isAlive(entity) bool` — Checks generation, world tag, and alive flag.
- `world.getGuid(entity) ?EntityGuid` — Returns the persistent GUID if alive.
- `world.set(entity, T, value) !void` — Attaches or updates component `T`. Auto-registers `T` if needed (alignment must be a power of two <= 64 bytes).
- `world.get(entity, T) ?*T` / `world.getConst(entity, T) ?*const T` — Returns a pointer to component `T`.
- `world.has(entity, T) bool` — Checks component presence.
- `world.remove(entity, T) !bool` — Removes component `T` and records a removal event for `removedSince(T)`.
- `world.enableChangeTracking(T) !void` — Opt-in change tracking (`added`/`changed` filters) for component `T`.
- `world.removedSince(T)` — Queries removals since `world.query_since`; system callbacks should use `ctx.removedSince(T)` so each system gets its own cursor.
- `world.registerDynamicComponent(name, size) !ComponentTypeId` — Registers a runtime-sized component pool.
- `world.setRaw(entity, type_id, bytes) !void` / `world.getRaw(entity, type_id) ?[]u8` — Raw byte access for schemas and scripting bridges.

The scheduler prunes removal records against recurring simulation-stage systems. Startup and
shutdown systems do not retain the full gameplay history; shutdown callbacks can inspect records
that remain retained for recurring consumers. `tickFixed()` advances the cursors of stages it skips,
so systems in those stages do not pin the removal log indefinitely.

### Queries

`World.query` caches component pool pointers during `init()` for zero-hash-lookup iteration and supports `.read`, `.write`, `.without`, `.optional`, `.added`, and `.changed` clauses:

```zig
fn movementSystem(ctx: *engine.SystemContext) !void {
    const dt = ctx.fixedDeltaSeconds();
    var q = try ctx.query(.{ .write = .{Position}, .read = .{Velocity} });
    defer q.deinit();

    while (q.next()) |row| {
        const pos = row.write(Position);
        const vel = row.read(Velocity);
        pos.x += vel.x * dt;
        pos.y += vel.y * dt;
    }
}
```

> **Note:** Always call `defer q.deinit();`. Structural mutations (`spawn`, `despawn`, `set`, `remove`) are rejected while `active_queries > 0`. Use `ctx.commands` during iteration.

---

## 3. Scheduler (`src/core/scheduler.zig`)

### Stages (`Stage`)

1. `.startup` (runs once during `initialize()`)
2. `.pre_update`
3. `.fixed_update` (driven by fixed-timestep accumulator)
4. `.update`
5. `.post_update`
6. `.render_extract` (runs only when `scheduler.render_extract_enabled == true`, e.g., when a graphics module is active)
7. `.shutdown` (runs once during `shutdown()`)

### `SystemDescriptor`

```zig
try app.addSystem(.{
    .name = "physics.integrate",
    .stage = .fixed_update,
    .run = integrateSystem,
    .reads = &.{"Velocity"},
    .writes = &.{"Position"},
    .before = &.{"physics.collide"},
    .after = &.{"input.sample"},
});
```

- Systems within each stage are topologically sorted using `before`/`after` constraints.
- Cycles return `error.DependencyCycle`; invalid `fixed_dt` (zero/negative/NaN/inf) returns `error.InvalidFixedTimestep`.
- `scheduler.setParallel(io)` (or `AppConfig.enable_parallel = true`) enables concurrent execution of conflict-free `.worker`/`.any` systems grouped by `Scheduler.parallelBatches`, with per-task ticks and per-task `CommandBuffer`s merged deterministically in schedule order.
- `CommandBuffer.apply()` is transactional (pre-allocates before mutating so OOM leaves no partial state) and runs automatically at the end of every stage.

---

## 4. CommandBuffer (`src/core/commands.zig`)

Queues deferred mutations and events to be applied safely at stage barriers:

- `commands.spawn() !void`
- `commands.despawn(entity) !void`
- `commands.set(entity, T, value) !void`
- `commands.remove(entity, T) !void`
- `commands.emit(envelope: EventEnvelope) !void`
- `commands.apply(world, events) !void`

---

## 5. EventBus (`src/core/events.zig`)

Bounded, owner-scoped event queue using `EventEnvelope`:

```zig
pub const EventEnvelope = struct {
    name: []const u8,
    payload: []const u8,
    world_id: u64 = 0,
    entity_handle: u64 = 0,
};
```

- `events.subscribe(owner_id, event_name, callback, user_data) !SubscriptionId` — Supports exact names or `"*"` wildcard.
- `events.unsubscribe(sub_id) bool`
- `events.unsubscribeByOwner(owner_id) usize` — Cancels all subscriptions owned by an unloading module or plugin.
- `events.post(envelope) !void` — Enqueues an event, enforcing `max_queue_len` and `overflow_policy` (`dropped_events` counter incremented on overflow).
- `events.drain() usize` — Dispatches all queued events to matching subscribers.

In a parallel system, `SystemContext.events` is a post-only worker view. `post` buffers up to the
full EventBus capacity for that system; the scheduler merges buffers in schedule order, preserving
the serial overflow result. If the batch exceeds `AppConfig.parallel_event_buffer_budget_bytes`,
the scheduler runs it serially. Dynamically allocated payload bytes are outside this inline-storage
budget. A worker view rejects `subscribe`, returns `false`/`0` from unsubscribe
operations, returns zero from `drain`, reports only its local pending count, and leaves bus counters
at zero until merge. The owning `App.events` bus retains subscriptions and reports aggregate counters.

---

## 6. ResourceRegistry (`src/core/resources.zig`)

Type-erased singleton storage keyed by `@typeName(T)` hash with hash-collision detection and deterministic **reverse-insertion order** destruction on `deinit()`:

- `resources.insert(T, value) !void` (caller retains ownership of any external heap allocations unless a destructor is registered)
- `resources.get(T) ?*T` / `resources.getConst(T) ?*const T`
- `resources.contains(T) bool`
- `resources.remove(T) bool`

---

## 7. Diagnostics (`src/core/diagnostics.zig`)

Finite-retention ring buffer for structured logs and frame telemetry:

- `diagnostics.log(level, subsystem, message) !void` (`LogLevel`: `.debug`, `.info`, `.warn`, `.err`)
- `diagnostics.count() usize`
- `diagnostics.get(idx) ?LogRecord` (chronological order, `0` = oldest retained)
- `diagnostics.evicted_logs`, `diagnostics.total_logs`, `diagnostics.frame_count`
