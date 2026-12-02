# `default-plugins` (`official.default_modules`)

Optional convenience bundle that registers the standard headless module stack (`window`, `graphics`, `ui-core`, `assets`, `scene`, `prefab`, `physics`, `scripting-host`, `toml_format`, `json_format`, `camera`, `input`, `input-haptics`, `state`, and `audio`) via `registerDefaultModules(app)`. `registerSimulationModules(app)` registers the shared backend-neutral simulation, scene, asset, and service modules for custom platform compositions. Physics uses its headless no-op service until a backend is selected; native physics and audio backends remain optional.

## Design

- Keeps `src/core/` completely free of optional dependencies.
- Intended for applications that want an ergonomic one-call setup while retaining full modularity.
- The integrated SDK's `headless` bootstrap profile delegates to this bundle. Desktop SDL3/wgpu composition reuses `registerSimulationModules` through `@import("zengy").bootstrap`.
