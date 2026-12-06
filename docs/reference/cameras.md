# Cameras

**Namespace:** `zengy.renderer.camera`

`Camera`, `CameraPose`, `Projection`, `Viewport`, `RenderTarget`, `RenderLayers`, `FreeCamera`, and `CameraRig`. `CameraPose.lookAt(eye,target,up)` computes a view. `Camera.worldToViewport` and `viewportToWorld` return optional values; `CameraService.sortedActiveCameras` returns ordered cameras. Perspective FOV is in radians; orthographic scale depends on viewport/scaling mode. Set a valid active camera before rendering.

`CameraRig` follows an entity using its active presentation transform, falling back to the propagated world transform. It smooths follow with frame-rate independent response, clamps camera position to optional region bounds, supports multiplicative zoom, and snaps after a target change or a displacement over `teleport_distance`. Call `reset` after an explicit teleport or region transition. Camera ray and projection coordinates use the camera viewport's pixel dimensions; convert logical pointer coordinates to the matching viewport coordinate space when the window uses a non-unit DPI scale.

## See also

- [Readme](README.md)
- [Zig Projects](../getting-started/zig-projects.md)

## Source reference

- [src/renderer/camera/camera.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/renderer/camera/camera.zig)
