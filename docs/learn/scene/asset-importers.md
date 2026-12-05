# Asset importers

Load a custom file format through your package.

Implement an `ImporterDescriptor` with the format extension, priority and import callback. Register using `zengy.assets.registerPluginImporter(app, descriptor)` during package build so cleanup is associated with its owner. A callback receives allocator, URI and raw bytes, and returns an `AssetArtifact`. Validate input and handle malformed data. Asynchronous import work must publish results on the host thread using `AssetRequest.complete`.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/assets/assets.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/assets/assets.zig)
