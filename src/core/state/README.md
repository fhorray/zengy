# `state` (`official.state`)

Typed finite state machine and `inState` run-condition helpers for `zengy`'s `Scheduler`.

## Usage

```zig
const state = @import("state");

const GameState = enum { menu, playing, paused };

try app.registerModule(state.module());
try state.registerState(&app, GameState, .menu);

try app.addSystem(.{
    .name = "gameplay.update",
    .run = updateGameplay,
    .run_if = state.inState(GameState, .playing),
});
```

Transitions queued via `StateMachine(GameState).set(.playing)` are flushed deterministically in `.pre_update` and emit `state.exited` / `state.entered` events on `EventBus`.

Use `StateMachine(GameState).setGuard(ctx, callback)` to reject transitions before they are applied. `addOnEnterSystem` and `addOnExitSystem` register `.update` systems that run once during the frame in which the selected state is entered or exited.

`addOnTransitionSystem` matches an exact transition. `SubStateMachine(ParentState, ChildState)` can queue child transitions while inactive and applies them when its configured parent state becomes active; use `inSubState` to gate systems. `inComputedState` derives a state from another resource. Entities tagged with `DespawnOnEnter(State, value)` or `DespawnOnExit(State, value)` can be removed at the command barrier using the matching registration helper.
