# Occlusion Fade Plugin Example

This headless example tests a camera-to-focus sight-line contract, segment-to-box intersection, and restoration of fade state when an occluder no longer blocks the view.

Run it with:

```sh
zig build run-occlusion-fade
zig build test-occlusion-fade
```

`FadeState.alpha` is the output a renderer or material adapter can consume. The example keeps the spatial calculation independent of a rendering backend; it does not claim to provide a complete material pipeline or a production spatial index.
