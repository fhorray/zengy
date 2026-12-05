# Services

**Namespace:** `zengy.core.ServiceRegistry`

Services expose capability name, major version, provider ID, owner ID and pointer/size contract. Modules declare requirements/provisions; registry resolves providers and checks exclusive constraints. Prefer typed resources in static Zig code. Validate ABI and pointer size for native access; never retain an owner-revoked pointer. Module lifecycle handles ordered startup and reverse shutdown.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/service_registry.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/service_registry.zig)
- [src/core/module_registry.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/module_registry.zig)
