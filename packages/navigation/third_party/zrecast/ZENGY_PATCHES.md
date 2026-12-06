# Local Zig 0.17.1 compatibility changes

This directory is based on zrecast v0.1.1, upstream commit
`d748632d5a30ec62631f2feed2eb11b0b289a065`. RecastNavigation remains the
separately pinned v1.6.0 source recorded in `UPSTREAM.md`.

The upstream package metadata declares Zig 0.16 support, but the checked-in
build script and test sources use constructs removed before the repository's
pinned Zig 0.17.1. The following narrow source changes keep the package
buildable without changing its algorithms or ABI:

- `build.zig`: use `.debug` for the optimization tag and Zig 0.17 struct type
  reflection (`@typeInfo(...).@"struct"`, `field_names`, and `field_types`).
- `src/navmesh.zig`, `src/tilecache.zig`, and `src/integration_test.zig`:
  replace removed array repetition expressions with typed `@splat` initializers
  and use explicit compile-time string concatenation where required.

Keep `LICENSE`, `UPSTREAM.md`, and `BINDING.md` with this source. When updating
the binding, compare against the pinned upstream revision and record any new
local compatibility changes here.
