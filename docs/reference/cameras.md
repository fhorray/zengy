# Cameras

**Namespace:** `zengy.renderer.camera`

`Camera`, `CameraPose`, `Projection`, `Viewport`, `RenderTarget`, `RenderLayers`, `FreeCamera`. `CameraPose.lookAt(eye,target,up)` computes a view. `Camera.worldToViewport` and `viewportToWorld` return optional values; `CameraService.sortedActiveCameras` returns ordered cameras. Perspective FOV in radians; orthographic scale depends on viewport/scaling mode. Set a valid active camera before rendering.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/renderer/camera/camera.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/camera/camera.zig)
