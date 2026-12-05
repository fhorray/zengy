# Components and systems

Define reusable gameplay and its scheduler contract.

Register types using `app.registerComponent`; register systems using `app.addSystem`, with stable names, stage, before/after sets, and canonical access keys. Make operations explicit through `SystemContext`, and use deferred commands for structural changes. Avoid duplicate ownership of a component's semantics. Public schema registration and migrations let the consumer persist data across versions.

## See also

- [Readme](README.md)
- [Using Packages](../using-packages.md)

## Source reference

- [src/core/app.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/app.zig)
- [src/core/scheduler.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/scheduler.zig)
- [src/core/access.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/access.zig)
