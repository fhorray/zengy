# Shader & Material Framework (`zengy.renderer.shaders` & `zengy.renderer.materials`)

`zengy` provides a headless-safe **WESL/WGSL shader composition system** and an **extensible 3D material registry** built on top of `AssetService` and the `wgpu` PBR renderer.

## Public APIs

- **`zengy.renderer.shaders`** (`src/renderer/render_3d/shaders.zig`):
  - `ShaderAsset` & `ShaderHandle` (`TypedAssetHandle(ShaderAsset)`)
  - `ShaderAssetLoader` — automatically registered for `.wesl` and `.wgsl` extensions when `render_3d` starts with an `AssetService`
  - `ShaderLibrary` & `composeWithFeatures(...)` — CPU-only modular WESL linker supporting `import zengy::...;`, `@if(...)` feature flags, cycle detection (`error.ShaderImportCycle`), and `LineMapping` for diagnostics
  - `builtin.registerBuiltinModules(&lib)` — registers built-in `zengy::core::*` and `zengy::pbr::*` WESL modules
- **`zengy.renderer.materials`** (`src/renderer/render_3d/materials.zig`):
  - `MaterialDescriptor`, `MaterialBindings`, `MaterialPipelineState`, `UniformLayout`
  - `ExtendedMaterial(StandardMaterial, Extension)`
  - `MaterialRegistry` (also exposed via `zengy.renderer.render_3d.pbr.MaterialRegistry`) with `registerType`, `unregisterType`, `addTyped`, `getTyped`, `updateTyped`, and `remove`

## GPU Binding Conventions

Custom materials bind their uniform buffer at **`@group(0) @binding(3)`** (dynamic offset, 256-byte aligned per draw, zero-initialized before upload). Standard PBR vertex/frame/fragment uniforms remain at `@group(1)`, `@group(2)`, and `@group(3)`.

- **Pipeline caching**: Pipelines are cached by `(material_type_id, structural_shader_hash, double_sided, blend, reuse_depth, motion_vectors)`. Updating instance uniforms via `updateTyped()` updates GPU buffers without recompiling pipelines.
- **Error fallback**: If a custom shader fails to compile on the GPU, `wgpu` falls back to a visible magenta/black 3D checkerboard pipeline.

## Example

Run the interactive showcase with:

```sh
zig build run-visual-custom-material -Dzengy-profile=desktop
```

Controls: `Q`/`E`/`A`/`D` orbit, `W`/`S` zoom, `P` pause, `R` live WESL hot-reload (alternating between live GPU shader update and cycle-rejection diagnostic).
