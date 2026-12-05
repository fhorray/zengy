# Visual regression testing

```sh
zig build capture-check -Dzengy-profile=desktop
zig build capture-update -Dzengy-profile=desktop
```

Use a compatible GPU/driver and window pixel size. The harness renders fixed PBR scenarios and writes final PNG, HDR preview, stats, timing and failure diff data under `zig-out/capture/`. HDR NaN/Inf, pixel differences, speckles, contrast and luminance checks catch visual failures. `ZENGY_CAPTURE_DIR`, `ZENGY_CAPTURE_GOLDEN`, `ZENGY_CAPTURE_UPDATE`, `ZENGY_CAPTURE_FILTER` configure runs. Keep separate golden profiles for adapters; inspect diffs before updating references. The existing profile is Windows RX 7600; do not overwrite it on another device. `zig build test -Dcapture=true` requests capture checks where configured. CPU/GPU timing is diagnostic, not a golden image quality gate.

## See also

- [Readme](README.md)

## Source reference

- [src/testing/render_regression.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/testing/render_regression.zig)
- [examples/visual-pbr/main.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/examples/visual-pbr/main.zig)
- [build/examples.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/build/examples.zig)
