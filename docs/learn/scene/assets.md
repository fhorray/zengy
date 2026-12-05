# Assets

Load resources once and reuse their handles.

`AssetService.loadFromBytes(uri, bytes)` resolves an importer, caches by URI and returns a generational handle. `getBytes` reads cached data; `getVersion` observes reloads. `loadTypedFromBytes` adds decoded typed data. Reload failures should not destroy the previously active asset. Track dependencies and use `unloadIfUnreferenced` where appropriate. A URI is a cache identity, not a guarantee of filesystem or network loading; pass source bytes or use an explicit loader.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/assets/assets.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/assets/assets.zig)
