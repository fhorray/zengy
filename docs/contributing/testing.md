# Testing

Run the source suite in both optimization modes:

```sh
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
python3 tools/ci/check_architecture.py --self-test
python3 tools/ci/check_architecture.py
```

Choose relevant focused test targets and add regression tests for bugs. Run real-provider tests separately from mock/reference tests. Use a clean disposable consumer for CLI install validation. Document OS, adapter, toolchain, commands, exit status and skipped checks. Test counts change; do not hard-code counts in public docs. Do not refresh golden files to hide a regression.

## See also

- [Readme](README.md)

## Source reference

- [build/tests.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build/tests.zig)
- [.github/workflows/ci.yml](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/.github/workflows/ci.yml)
