# Asset service

**Namespace:** `zengy.assets.AssetService`

`loadFromBytes(uri,raw_source)`, `loadTypedFromBytes`, `getTyped(T,handle)`, `getBytes`, `getVersion`, `reload`, `reloadAndInvalidate`, `unload`, `unloadIfUnreferenced`, `addDependency`, `dependenciesOf`, `dependentsOf`, `collectGarbage`. `registerImporter`, `registerPluginImporter` support custom formats. `requestImport(pool,uri,bytes)` returns an `AssetRequest` with `state`, `cancel`, `complete`, `deinit`; commit on host thread. Retired data remains until garbage collection; handle generations prevent stale reuse.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/assets/assets.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/assets/assets.zig)
