# Physics

Physics is integrated as an ECS contract; choose one compatible solver. Jolt is the recommended first provider, but its wrapper exposes a subset of Jolt.

## Contents

- [Enable physics](setup.md) — Install and verify a compatible solver before using physics.
- [Rigid bodies](rigid-bodies.md) — Choose static, dynamic or kinematic motion.
- [Colliders](colliders.md) — Describe the shape of an entity for physics.
- [Collision layers](collision-layers.md) — Separate gameplay categories such as player and world.
- [Forces and impulses](forces-and-impulses.md) — Apply sustained acceleration or an immediate velocity change.
- [Physics materials](physics-materials.md) — Tune friction and bounce independently of visual materials.
- [Spatial queries](spatial-queries.md) — Find physical objects along a ray or in a volume.
- [Sensors and triggers](sensors-and-triggers.md) — Represent a non-solid region such as a pickup zone.
- [Collision events](collision-events.md) — React to contacts without polling every entity pair.
- [Kinematic bodies](kinematic-bodies.md) — Move controlled objects without ordinary dynamic authority.
- [Physics interpolation](interpolation.md) — Smooth visual movement between fixed ticks.
- [Character movement](character-movement.md) — Build a small character motor with available primitives.
- [Backend capabilities](backend-capabilities.md) — Select features by what the provider actually implements.
