struct CompositeParams {
    trace_size: vec2<u32>,
    source_size: vec2<u32>,
}

struct FragmentOutput {
    @location(0) color: vec4<f32>,
}

@group(0) @binding(0) var hdr_image: texture_2d<f32>;
@group(0) @binding(1) var delta_image: texture_2d<f32>;
@group(0) @binding(2) var guide_image: texture_2d<f32>;
@group(0) @binding(3) var depth_image: texture_depth_2d;
@group(0) @binding(4) var surface_image: texture_2d<f32>;
@group(1) @binding(0) var<uniform> params: CompositeParams;

fn decodeNormal(e: vec2<f32>) -> vec3<f32> {
    var n = vec3(e, 1.0 - abs(e.x) - abs(e.y));
    if (n.z < 0.0) {
        let folded = (1.0 - abs(n.yx)) * select(vec2(-1.0), vec2(1.0), n.xy >= vec2(0.0));
        n = vec3(folded, n.z);
    }
    return normalize(n);
}

@fragment
fn main(@location(0) v_ndc: vec2<f32>, @builtin(position) position: vec4<f32>) -> FragmentOutput {
    let source_px = clamp(vec2<i32>(position.xy), vec2<i32>(0), vec2<i32>(params.source_size) - vec2<i32>(1));
    let hdr = textureLoad(hdr_image, source_px, 0);
    let surface = textureLoad(surface_image, source_px, 0);
    let depth = textureLoad(depth_image, source_px, 0);
    if (surface.z < 0.0 || depth >= 0.99999) {
        return FragmentOutput(hdr);
    }

    let uv = position.xy / vec2<f32>(params.source_size);
    let low_position = uv * vec2<f32>(params.trace_size) - vec2(0.5);
    let base = vec2<i32>(floor(low_position));
    let normal = decodeNormal(surface.xy);
    var delta = vec3(0.0);
    var weight_sum = 0.0;
    for (var y = 0; y <= 1; y += 1) {
        for (var x = 0; x <= 1; x += 1) {
            let trace_px = clamp(base + vec2<i32>(x, y), vec2<i32>(0), vec2<i32>(params.trace_size) - vec2<i32>(1));
            let guide = textureLoad(guide_image, trace_px, 0);
            let low_delta = textureLoad(delta_image, trace_px, 0).xyz;
            let guide_normal = decodeNormal(guide.xy);
            let depth_weight = exp(-abs(guide.z - depth) * 256.0);
            let normal_weight = pow(max(dot(normal, guide_normal), 0.0), 16.0);
            let spatial = 1.0 / (1.0 + dot(vec2<f32>(trace_px) + vec2(0.5) - low_position, vec2<f32>(trace_px) + vec2(0.5) - low_position));
            let weight = depth_weight * normal_weight * spatial;
            delta += low_delta * weight;
            weight_sum += weight;
        }
    }
    let reconstructed = select(vec3(0.0), delta / max(weight_sum, 0.00001), weight_sum > 0.0001);
    return FragmentOutput(vec4(max(hdr.xyz + reconstructed, vec3(0.0)), hdr.w));
}
