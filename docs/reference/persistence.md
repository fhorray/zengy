# Save-game persistence

**Namespace:** `zengy.serialization.persistence`

`Store` manages named save slots, independent user settings, and standalone backup files. A `SaveDocument` is one coherent, game-owned snapshot containing metadata, reflected world bytes, resource sections, and region snapshots. Capture world and live resource data at a safe scheduler boundary; `saveAsync` copies the complete document before returning, then writes that owned copy through the I/O task pool. It never reads ECS state from a worker.

Each slot save writes and validates a new immutable generation before atomically publishing its pointer. The store retains the current and previous committed generations and loads the previous one if the current generation is corrupt or incomplete. Checksums detect accidental corruption; they do not authenticate a save against deliberate edits. Save publications are serialized within this process. The default file limit is 256 MiB and can be changed with `StoreOptions`.

The save container format is version 1. The reflected world snapshot format is version 3. Older container and world snapshot formats are rejected; no compatibility fallback or automatic save migration is provided. Registered component-schema migrations remain available through reflection. Resource codecs require an exact schema version and stage all known resources before committing. Unknown optional resource sections can be ignored by a game; unknown required sections fail restoration. Region schema versions and payloads are stored for game-owned region loading logic.

Use `stableId(namespace, name)` for deterministic content, region, resource-codec, and spawned-instance identities. Region snapshots can hold mutable region payloads, tombstones for authored content removed by gameplay, and records for spawned entities. `RegionStore` deep-copies snapshots so streamed-out region state remains independent of resident ECS entities.

`ResourceCodecRegistry` captures registered resources in dependency order and restores them with prepare-then-commit semantics. Codec callbacks and their context must remain valid until unregistered; unregister an owner only after its dependents have been removed. A codec's `commit_fn` consumes its staged value and must not fail, while `discard_fn` releases staged values when preparation fails.

`LoadTransaction.apply` provides the application boundary for loading: its prepare callback builds replacement world, resource, and service state without changing the active game, then its no-fail commit callback swaps that prepared state in. The application composes this with `ResourceCodecRegistry`; neither API assumes a particular game-world layout.

`AutosavePolicy.isDue` checks a caller-provided clock. `AutosaveCoalescer` owns one latest pending snapshot while at most one worker save is active. Call `pump` from the application loop to submit work and observe progress/results. Its `deinit` cancels and waits for an active operation, so the associated task pool must remain alive until cleanup finishes. `AsyncSave` is also caller-owned and must be deinitialized after completion.

Settings are stored separately from gameplay slots. `Store.list`, `Store.load`, and `Store.loadSettings` return allocator-owned values with documented deinitializers or caller frees. Slot IDs are restricted to ASCII letters, digits, `_`, and `-` to keep them within the configured save root.

## See also

- [Serialization](serialization.md)
- [Reflection and schemas](reflection.md)
- [World and entities](world.md)

## Executable coverage

The persistence module tests cover slot roundtrips across a reopened store, settings, backup import/export, interrupted generation publication and recovery, corruption and size limits, resource dependency ordering and rollback, region snapshot ownership, async save cancellation and coalescing, and staged load transactions.

## Source reference

- [src/serialization/persistence.zig](../../src/serialization/persistence.zig)
- [src/core/reflection.zig](../../src/core/reflection.zig)
