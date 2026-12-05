# Python entities

```python
import zengy
entity = zengy.spawn_entity()
if zengy.is_alive(entity):
    zengy.log("Entity exists")
```

An integer handle is not a Python object with arbitrary component properties. This provider does not expose the full Zig ECS component/query API. Do not assume a spawned entity is visible or physical. Use the public Zig SDK or extend a provider for richer gameplay access.

## See also

- [Readme](README.md)

## Source reference

- [packages/scripting/python/src/scripting_python.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/python/src/scripting_python.zig)
- [packages/scripting/python/typings/zengy/__init__.pyi](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/packages/scripting/python/typings/zengy/__init__.pyi)
- [apps/runtime/src/runtime_shared.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/apps/runtime/src/runtime_shared.zig)
