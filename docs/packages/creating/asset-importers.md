# Custom asset importers

Implement an importer without editing engine core.

Provide an importer descriptor and register through `assets.registerPluginImporter`. Resolve format by extension and priority, return allocator-owned artifact data, reject invalid input and test reload/dependency behavior. Asset import tasks must not mutate the world from workers; publish on the host thread. Clean up owned registrations on stop.

## See also

- [Readme](README.md)
- [Using Packages](../using-packages.md)

## Source reference

- [src/assets/assets.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/assets/assets.zig)
