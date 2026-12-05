# Serialization

**Namespace:** `zengy.serialization.json`, `toml`

JSON/TOML services parse supported data formats; `TomlService.parseGameManifest` reads `[game]`. Reflection and scene snapshots handle supported component data and stable IDs. Prefabs use schema-versioned blobs and cooked format. Serialize game-owned persistent state, not arbitrary memory or live backend state. Validate malformed input and free allocated values via documented deinitializers.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/serialization/toml/toml_format.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/serialization/toml/toml_format.zig)
- [src/serialization/json/json_format.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/serialization/json/json_format.zig)
- [src/core/reflection.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/reflection.zig)
