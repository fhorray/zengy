# States

**Namespace:** Internal state module (bootstrap registered)

`registerState`, `StateMachine(T)`, `inState`, `justEntered`, `justExited`, `addOnEnterSystem`, `addOnExitSystem`, `addOnTransitionSystem`, substates, computed conditions and despawn markers. This source module is not directly exported by the current integrated public facade; do not import `state` from an external consumer unless its module is explicitly wired. Use its tests as the precise reference.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/state/state.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/state/state.zig)
- [src/zengy.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/zengy.zig)
