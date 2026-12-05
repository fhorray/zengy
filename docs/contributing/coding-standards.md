# Coding standards

Use English names and comments, explicit allocator ownership and error propagation. Format Zig changes with `zig fmt` on touched files. Prefer public SDK contracts over dependencies on private module layouts. Validate handles, bounds, serialized input and capability assumptions. Keep GPU work out of headless core and avoid mutating the world directly from worker threads. Systems declare access keys and ordering; extensions register and revoke owner-scoped callbacks. New features should come with a focused regression test and updated user documentation.

## See also

- [Readme](README.md)

## Source reference

- [src/core/access.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/access.zig)
- [src/core/app.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/app.zig)
- [tools/ci/check_architecture.py](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/ci/check_architecture.py)
