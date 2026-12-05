# Scheduler

**Namespace:** `zengy.core.scheduler`

`SystemDescriptor` carries `name`, `stage`, `run`, order constraints, access declarations and run conditions. `SystemSet(id)` defines a stable set. Use `.update`, `.fixed_update` or `.render_extract` as appropriate. Canonical access keys via `zengy.core.access.components/resources` avoid accidental conflicts; parallel jobs require correct metadata. `disableSystem`, `replaceSystemCallback`, `replaceSystem`, `removeSystem` are application-level controls before initialization. Removing a referenced system can invalidate the schedule.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/core/scheduler.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/scheduler.zig)
- [src/core/app.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/app.zig)
- [src/core/access.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/access.zig)
