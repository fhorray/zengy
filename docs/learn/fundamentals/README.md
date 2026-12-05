# Game development fundamentals

Build behavior from data. Start with entities and components, then schedule systems and communicate using events. These pages use Zig unless explicitly noted.

## Contents

- [Entities](entities.md) — Represent a player or item with an entity handle.
- [Components](components.md) — Give an entity game-specific data.
- [Systems](systems.md) — Apply behavior to all relevant entities every update.
- [Queries](queries.md) — Find entities by component composition.
- [Resources](resources.md) — Share game-wide settings rather than duplicating them on every entity.
- [Events](events.md) — Communicate a gameplay occurrence without directly coupling systems.
- [Time](time.md) — Move at the same rate at different frame rates.
- [States](states.md) — Keep menu, gameplay and pause behavior separate.
- [Relationships](relationships.md) — Model ownership, groups and links without embedding raw pointers.
