# Package Author Guidelines (`AGENTS.md` Template)

When authoring a third-party `zengy` plugin or package:

1. **Match your installed SDK revision**: Read the generated API reference (`zig-out/docs/llms.txt`, `zig-out/docs/api/<profile>/index.html`, or `zig-out/docs/ai/*.md`) matching your installed `zengy` commit and Zig version (`0.17.1`).
2. **Use public SDK imports only**: Import `@import("zengy")`, `@import("engine")`, or exported SDK modules (`physics`, `animation`, `character`). Never import internal private engine files.
3. **Check backend capabilities**: Query `App.services` / `PhysicsService` / `GraphicsDeviceService` for optional provider capabilities and return explicit errors when a required backend is absent.
4. **Declare ECS access and ordering**: Populate `reads`, `writes`, `before_sets`, and `after_sets` on every `SystemDescriptor`, and unregister owned resources/services in `stop` and `rollback`.
5. **Respect lifetimes & C ABI contracts**: Do not hold borrowed slices or entity pointers across despawns; when exporting C plugins (`include/engine_extension.h`), validate `struct_size` and `abi_major` before reading fields.
6. **Verify independently**: Compile and test your package against a headless `engine.App` fixture without opening private engine internals.
