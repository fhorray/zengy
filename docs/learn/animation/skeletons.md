# Skeletons

Represent a parent-before-child hierarchy of bones.

Initialize `Skeleton` with `Bone` records, each containing an optional parent and bind-local transform. Use `bindPose` to fill local transforms and `computeGlobalPose` to compute affine transforms. Allocate output slices for all bones. The affine result preserves shear under nonuniform scaled hierarchies. This does not upload skinning matrices or create a skinned mesh.

## See also

- [Readme](README.md)
- [Zig Projects](../../getting-started/zig-projects.md)

## Source reference

- [src/core/animation.zig](https://github.com/fhorray/zengy/blob/1ca549efea4f577a7674b0d8fa34eb70ef8459d5/src/core/animation.zig)
