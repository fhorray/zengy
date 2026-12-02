# Procedural World Plugin Example

This headless example tests seeded, endian-stable chunk generation and an ECS-backed streaming window that retains overlapping chunks while despawning chunks outside the active radius.

Run it with:

```sh
zig build run-procedural-world
zig build test-procedural-world
```

Chunks contain deterministic sample heights rather than render meshes or streamed asset handles. This is a focused test of plugin-owned world data and lifecycle, not a complete terrain renderer.
