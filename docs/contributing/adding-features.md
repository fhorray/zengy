# Adding features

Start with a user-facing requirement and identify the existing public contract. Prefer a package for game-specific behavior; extend core only for reusable infrastructure or a missing contract. Keep provider-specific code behind the relevant service; add capability checks rather than pretending all backends support a new operation. Include lifecycle, failure and cleanup tests. For new runtime languages, implement a provider and manual integration instructions; do not add language-specific CLI flags. Document public behavior, not transient implementation plans.

## See also

- [Readme](README.md)

## Source reference

- [src/physics/backend/interface.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/backend/interface.zig)
- [src/scripting/scripting_host.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/scripting/scripting_host.zig)
- [src/core/app.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/app.zig)
