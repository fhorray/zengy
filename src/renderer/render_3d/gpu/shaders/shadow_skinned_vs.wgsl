// Hand-maintained skinned shadow vertex shader for zengy.
struct ShadowSkinnedUniforms {
    light_mvp: mat4x4<f32>,
    skin_info: vec4<u32>,
}

struct VertexOutput {
    @builtin(position) @invariant gl_Position: vec4<f32>,
    @location(0) v_uv: vec2<f32>,
}

@group(1) @binding(0)
var<uniform> global: ShadowSkinnedUniforms;

@group(1) @binding(1)
var<storage, read> joint_matrices: array<mat4x4<f32>>;

fn skinPosition(pos: vec3<f32>, joints: vec4<u32>, weights: vec4<f32>) -> vec3<f32> {
    let base = global.skin_info.x;
    let count = global.skin_info.y;
    if (count == 0u) {
        return pos;
    }
    let p = vec4<f32>(pos, 1.0);
    var out_pos = vec4<f32>(0.0, 0.0, 0.0, 0.0);
    if (weights.x > 0.0 && joints.x < count) { out_pos += (joint_matrices[base + joints.x] * p) * weights.x; }
    if (weights.y > 0.0 && joints.y < count) { out_pos += (joint_matrices[base + joints.y] * p) * weights.y; }
    if (weights.z > 0.0 && joints.z < count) { out_pos += (joint_matrices[base + joints.z] * p) * weights.z; }
    if (weights.w > 0.0 && joints.w < count) { out_pos += (joint_matrices[base + joints.w] * p) * weights.w; }
    return out_pos.xyz;
}

@vertex
fn main(
    @location(0) in_pos: vec3<f32>,
    @location(1) in_normal: vec3<f32>,
    @location(2) in_uv: vec2<f32>,
    @location(3) in_joints: vec4<u32>,
    @location(4) in_weights: vec4<f32>,
) -> VertexOutput {
    _ = in_normal;
    var out: VertexOutput;
    out.v_uv = in_uv;
    let skinned_pos = skinPosition(in_pos, in_joints, in_weights);
    out.gl_Position = global.light_mvp * vec4<f32>(skinned_pos, 1.0);
    return out;
}
