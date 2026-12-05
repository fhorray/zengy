# Create packages

For authors of reusable extensions. The integration mechanism is separate from distribution; use the public SDK whenever possible.

## Contents

- [First package](first-package.md) — Create a minimal reusable Zig plugin.
- [Package structure](package-structure.md) — Organize distribution and runtime integration.
- [Plugin API](plugin-api.md) — Register your package behavior in a game.
- [Configuration](configuration.md) — Provide typed settings without global mutable defaults.
- [Dependencies](dependencies.md) — Compose packages without duplicating lifecycle graphs.
- [Components and systems](components-and-systems.md) — Define reusable gameplay and its scheduler contract.
- [Resources and events](resources-and-events.md) — Expose services while cleaning up owned registrations.
- [Extending physics](extending-physics.md) — Build a solver-independent gameplay package.
- [Extending rendering](extending-rendering.md) — Insert a pass at a documented Prism hook.
- [Custom asset importers](asset-importers.md) — Implement an importer without editing engine core.
- [Native extensions](native-extensions.md) — Integrate C, C++ or Rust through the versioned host.
- [Scripting runtime packages](scripting-runtimes.md) — Integrate a language without teaching the CLI about it.
- [Testing packages](testing.md) — Validate behavior and lifecycle independently of the engine repository.
- [Publishing packages](publishing.md) — Distribute an independently versioned package.
