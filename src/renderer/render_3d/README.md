# Render 3D

This is a first-party engine source directory. For supported APIs and usage, see [the public reference](../../../docs/reference/renderer.md). For development and validation, see [Contributing](../../../docs/contributing/README.md). The source is authoritative for implementation details; historical plans are not maintained here.

Static mesh LOD uses the public `MeshLod` component beside `MeshRef`; it selects a pre-authored mesh by camera distance with hysteresis and preserves the original mesh as the closest level.
