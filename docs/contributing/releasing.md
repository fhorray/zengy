# Release and distribution

The release workflow resolves a version tag, builds ReleaseSafe artifacts and publishes GitHub Releases. It stages Windows x64 ZIP, Linux x64 TAR.GZ and macOS arm64 TAR.GZ with CLI, runtime, native libraries, header and license notices. Smoke-test extracted bundles, not only build-tree binaries. Verify executable names, toolchain, ABI match, clean project creation/run and clean package install before claiming release readiness. Publish only after authorized tagging/review. The manifest version is not a released version. Current workflow uses `zengy`; when renaming, update build target, staged archive, runtime lookup, smoke tests and docs together.

## See also

- [Readme](README.md)

## Source reference

- [.github/workflows/release.yml](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/.github/workflows/release.yml)
- [tools/ci/resolve_release.py](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/tools/ci/resolve_release.py)
- [build/tools.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build/tools.zig)
