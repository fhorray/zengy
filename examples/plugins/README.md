# Plugin Examples

This directory groups examples whose main purpose is to demonstrate a plugin extension path or plugin composition pattern.

- `runtime-ui/` — a game-owned tools screen and runtime controls implemented by a composed plugin.
- `fog-of-war/` — a WGSL overlay registered through Prism's production PBR extension hook.
- `rts-foundation/` — an RTS framework composed from gameplay plugins, with selection, formation, and group orders.
- `top-down-game/` — a small consumer that composes gameplay plugins without the RTS framework.
- `advanced-navigation/` — deterministic obstacle routing and crowd movement through plugin-owned ECS contracts.
- `occlusion-fade/` — camera sight-line intersection and material fade-state calculation, tested headlessly.
- `procedural-world/` — deterministic chunk generation and overlapping-window streaming in the ECS.
- `native-c/` — a native shared-library plugin using the versioned C ABI.

`examples/gameplay-plugins/` stays at the examples root because it provides reusable generic gameplay plugins consumed by other examples. The directory is a small shared example library rather than a focused demo.
