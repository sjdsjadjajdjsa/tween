#include <metal_stdlib>
using namespace metal;

struct VOut {
    float4 position [[position]];
    float2 uv;
};

// One quad, scaled so the picture keeps its shape inside the window.
vertex VOut tween_vertex(uint vid [[vertex_id]], constant float2 &scale [[buffer(0)]]) {
    const float2 pos[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    const float2 uv[4]  = { float2(0, 1),   float2(1, 1),  float2(0, 0),  float2(1, 0) };
    VOut out;
    out.position = float4(pos[vid] * scale, 0, 1);
    out.uv = uv[vid];
    return out;
}

// NV12 straight from the capture card: brightness (Y) and colour (CbCr) planes,
// turned into RGB here on the GPU (BT.709, video range) instead of on the CPU.
fragment float4 tween_fragment_nv12(VOut in [[stage_in]],
                                    texture2d<float> luma [[texture(0)]],
                                    texture2d<float> chroma [[texture(1)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float y = luma.sample(s, in.uv).r;
    float2 cbcr = chroma.sample(s, in.uv).rg;
    y = (y - 16.0 / 255.0) * (255.0 / 219.0);
    cbcr = (cbcr - 128.0 / 255.0) * (255.0 / 224.0);
    float3 rgb = float3(y + 1.5748 * cbcr.y,
                        y - 0.1873 * cbcr.x - 0.4681 * cbcr.y,
                        y + 1.8556 * cbcr.x);
    return float4(saturate(rgb), 1);
}

// Lookahead: the newest frame pushed forward along a motion field, so the picture shows where things
// are heading instead of waiting for the next real frame. `phase` is how far into the gap to predict,
// `sign` picks which way the field points. Edges clamp: a soft smear at the border beats a black bar.
fragment float4 tween_fragment_warp(VOut in [[stage_in]],
                                    texture2d<float> luma [[texture(0)]],
                                    texture2d<float> chroma [[texture(1)]],
                                    texture2d<float> motion [[texture(2)]],
                                    constant float3 &params [[buffer(0)]]) {   // phase * sign, 1/W, 1/H
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    float2 vector = motion.sample(nearest, in.uv).rg;
    float2 uv = clamp(in.uv + vector * float2(params.y, params.z) * params.x, 0.0, 1.0);
    float y = luma.sample(s, uv).r;
    float2 cbcr = chroma.sample(s, uv).rg;
    y = (y - 16.0 / 255.0) * (255.0 / 219.0);
    cbcr = (cbcr - 128.0 / 255.0) * (255.0 / 224.0);
    float3 rgb = float3(y + 1.5748 * cbcr.y,
                        y - 0.1873 * cbcr.x - 0.4681 * cbcr.y,
                        y + 1.8556 * cbcr.x);
    return float4(saturate(rgb), 1);
}

// YUY2 ("yuvs") exactly as the capture card sends it: packed 4:2:2, read with the GPU's own
// 4:2:2 texture format (it fills in the colour between pixels), then turned into RGB here.
fragment float4 tween_fragment_yuy2(VOut in [[stage_in]], texture2d<float> frame [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float3 p = frame.sample(s, in.uv).rgb;   // r = Cr, g = Y, b = Cb
    float y = (p.g - 16.0 / 255.0) * (255.0 / 219.0);
    float cb = (p.b - 128.0 / 255.0) * (255.0 / 224.0);
    float cr = (p.r - 128.0 / 255.0) * (255.0 / 224.0);
    float3 rgb = float3(y + 1.5748 * cr,
                        y - 0.1873 * cb - 0.4681 * cr,
                        y + 1.8556 * cb);
    return float4(saturate(rgb), 1);
}

// Fallback if a card only hands over ready-made RGB frames.
fragment float4 tween_fragment_rgb(VOut in [[stage_in]], texture2d<float> frame [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    return frame.sample(s, in.uv);
}
