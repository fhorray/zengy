# Advanced Navigation Plugin Example

This headless example exercises a plugin-owned obstacle grid, deterministic breadth-first pathfinding, and fixed-update movement for a crowd of ECS agents.

Run it with:

```sh
zig build run-advanced-navigation
zig build test-advanced-navigation
```

The navigation grid and route storage use fixed capacities so pathfinding stays deterministic and allocation-free during updates. This example is a contract test, not a production navigation framework: it does not implement asynchronous jobs, dynamic navmesh baking, or large-world partitioning.
