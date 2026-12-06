# Serialization

**Namespace:** `zengy.serialization.json`, `toml`

JSON/TOML services parse supported data formats; `TomlService.parseGameManifest` reads `[game]`. Reflection world snapshots use format v3 and persist entity GUIDs, reflected component fields, and GUID-based entity references; older world snapshot formats are rejected. Prefabs use schema-versioned blobs and cooked format. Save slots, resource codecs, settings, region snapshots, asynchronous autosaves, checksummed generations, and recovery are available through [`zengy.serialization.persistence`](persistence.md). Serialize game-owned persistent state, not arbitrary memory or live backend state. Validate malformed input and release loaded values through their documented deinitializers.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/serialization/toml/toml_format.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/serialization/toml/toml_format.zig)
- [src/serialization/json/json_format.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/serialization/json/json_format.zig)
- [src/core/reflection.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/reflection.zig)
