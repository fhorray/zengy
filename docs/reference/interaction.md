# Interaction

**Namespace:** `zengy.interaction.picking`

`PickingService` performs deterministic pointer hit testing for UI, 2D, and 3D, with pluggable backends. `Pickable3D`, `Pickable2D`, and `PickableUi` opt entities into those queries. UI hits have priority over world hits. Equal-priority, equal-distance hits resolve by stable entity handle.

Gameplay can attach `Interactable` to an entity and use `InteractionService` to turn ray, custom, or proximity candidates into game-owned intents. Selection filters disabled targets, range, collision layers, and optional line-of-sight checks. Candidate lists prefer interaction priority, then distance, then entity handle. UI hover can block selection. `selectHovered` and `confirm` distinguish targeting from player intent; confirmation returns the target and stable prompt key, while the game remains responsible for authoritative range and gameplay validation when applying the action. A target requiring line of sight cannot be selected unless a provider callback is installed.

The visual camera example demonstrates a follow rig, a farm scene with crop, door, and resident targets, keyboard/gamepad movement, visible hover prompts, tool and interaction actions, and switching between the farm and house. Using the tool action waters the demo crop patch; the game owns that effect. Run it with `zig build run-visual-camera` using the desktop profile.

## See also

- [Cameras](cameras.md)
- [Input](input.md)

## Source reference

- [src/interaction/picking/picking.zig](https://github.com/fhorray/zengy/blob/main/src/interaction/picking/picking.zig)
- [src/renderer/camera/camera.zig](https://github.com/fhorray/zengy/blob/main/src/renderer/camera/camera.zig)
