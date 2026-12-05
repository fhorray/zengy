# Package compatibility

Verify engine/SDK version, Zig toolchain, target OS and architecture, and native ABI compatibility. The engine host ABI is 1.0; the separate physics backend ABI is 4. Static plugins share type identity with the host SDK and must compile against a matching version. A descriptive plugin manifest does not enforce all compatibility automatically. Pin a source revision, check dependency hashes where applicable and test installation in a clean consumer. Never assume all packages support headless mode, GPU features, or script providers.

## See also

- [Using Packages](../using-packages.md)

## Source reference

- [src/core/abi.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/abi.zig)
- [src/physics/backend/cabi.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/physics/backend/cabi.zig)
- [tools/cli/plugin_manifest.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/cli/plugin_manifest.zig)
