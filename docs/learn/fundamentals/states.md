# States

Keep menu, gameplay and pause behavior separate.

The state subsystem supports transition guards, enter/exit/transition callbacks, substates and computed conditions. A state machine can gate a gameplay system while leaving UI active. Use a state enum and `registerState`, `inState`, `addOnEnterSystem` and `addOnExitSystem` in the state module. The module is registered by bootstrap, but the current public SDK does not re-export its helpers directly; consult the in-repository state tests for advanced composition rather than assuming `zengy.state` exists. Avoid treating pause as a shutdown.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/core/state/state.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/state/state.zig)
- [src/core/state/tests/state_tests.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/state/tests/state_tests.zig)
- [src/zengy.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/zengy.zig)
