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
// Sharpening: a four-tap unsharp mask on brightness only, inside the same draw call. Colour is left
// alone, so edges gain definition without fringing, and nothing is copied or added to the path.
static inline float tween_sharpen(texture2d<float> luma, sampler s, float2 uv, float amount) {
    float y = luma.sample(s, uv).r;
    if (amount <= 0.001) { return y; }
    float2 texel = 1.0 / float2(luma.get_width(), luma.get_height());
    float around = luma.sample(s, uv + float2(0.0, -texel.y)).r
                 + luma.sample(s, uv + float2(0.0,  texel.y)).r
                 + luma.sample(s, uv + float2(-texel.x, 0.0)).r
                 + luma.sample(s, uv + float2( texel.x, 0.0)).r;
    return saturate(y + amount * (4.0 * y - around));
}

// Colour grading for the picture: saturation, vibrance, contrast and warmth, applied in the draw that is
// already happening, so it costs nothing and adds no delay. Values are neutral at 0 (saturation 1).
struct ColourParams {
    float saturation;
    float vibrance;
    float contrast;
    float temperature;
    float dither;          // deband amount, 0 = off
};

// A cheap hash for ordered dither. Banding comes from 8-bit rounding on smooth gradients (skies, fog,
//  fade-outs); one least-significant-bit of noise breaks the steps without touching the picture elsewhere.
static inline float tween_noise(float2 uv) {
    float n = fract(sin(dot(uv, float2(12.9898, 78.233))) * 43758.5453);
    return n - 0.5;
}

static inline float3 tween_grade(float3 rgb, constant ColourParams &c) {
    if (c.temperature != 0.0) {
        rgb.r *= 1.0 + 0.15 * c.temperature;
        rgb.b *= 1.0 - 0.15 * c.temperature;
    }
    if (c.contrast != 0.0) {
        rgb = saturate((rgb - 0.5) * (1.0 + c.contrast) + 0.5);
    }
    float saturation = c.saturation;
    if (c.vibrance != 0.0) {
        // Vibrance favours the pixels that have little colour to begin with, so skin and sky gain without
        // the whole picture turning neon.
        float highest = max(max(rgb.r, rgb.g), rgb.b);
        float lowest = min(min(rgb.r, rgb.g), rgb.b);
        float existing = highest <= 0.0001 ? 0.0 : (highest - lowest) / highest;
        saturation += c.vibrance * (1.0 - existing);
    }
    if (saturation != 1.0) {
        float luma = dot(rgb, float3(0.2126, 0.7152, 0.0722));
        rgb = mix(float3(luma), rgb, saturation);
    }
    if (c.dither > 0.0) {
        rgb = saturate(rgb + tween_noise(rgb.xy * 4096.0 + rgb.z) * (c.dither / 255.0));
    }
    return saturate(rgb);
}

fragment float4 tween_fragment_nv12(VOut in [[stage_in]],
                                    texture2d<float> luma [[texture(0)]],
                                    texture2d<float> chroma [[texture(1)]],
                                    constant float &sharpen [[buffer(1)]],
                                    constant ColourParams &colour [[buffer(2)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float y = tween_sharpen(luma, s, in.uv, sharpen);
    float2 cbcr = chroma.sample(s, in.uv).rg;
    y = (y - 16.0 / 255.0) * (255.0 / 219.0);
    cbcr = (cbcr - 128.0 / 255.0) * (255.0 / 224.0);
    float3 rgb = float3(y + 1.5748 * cbcr.y,
                        y - 0.1873 * cbcr.x - 0.4681 * cbcr.y,
                        y + 1.8556 * cbcr.x);
    rgb = tween_grade(rgb, colour);
    return float4(saturate(rgb), 1);
}

// Lookahead: the newest frame pushed forward along a motion field, so the picture shows where things
// are heading instead of waiting for the next real frame. `params.x` is how far into the gap to predict,
// already scaled from Vision's flow units to pixels. Edges clamp: a soft smear at the border beats a black bar.
fragment float4 tween_fragment_warp(VOut in [[stage_in]],
                                    texture2d<float> luma [[texture(0)]],
                                    texture2d<float> chroma [[texture(1)]],
                                    texture2d<float> motion [[texture(2)]],
                                    constant float3 &params [[buffer(0)]],     // phase * px per flow unit, 1/W, 1/H
                                    constant float &sharpen [[buffer(1)]],
                                    constant ColourParams &colour [[buffer(2)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    float2 vector = motion.sample(nearest, in.uv).rg;
    float2 uv = clamp(in.uv + vector * float2(params.y, params.z) * params.x, 0.0, 1.0);
    float y = tween_sharpen(luma, s, uv, sharpen);
    float2 cbcr = chroma.sample(s, uv).rg;
    y = (y - 16.0 / 255.0) * (255.0 / 219.0);
    cbcr = (cbcr - 128.0 / 255.0) * (255.0 / 224.0);
    float3 rgb = float3(y + 1.5748 * cbcr.y,
                        y - 0.1873 * cbcr.x - 0.4681 * cbcr.y,
                        y + 1.8556 * cbcr.x);
    rgb = tween_grade(rgb, colour);
    return float4(saturate(rgb), 1);
}

// YUY2 ("yuvs") exactly as the capture card sends it: packed 4:2:2, read with the GPU's own
// 4:2:2 texture format (it fills in the colour between pixels), then turned into RGB here.
// Fallback only (NV12 is the path in use), so it has no sharpening or colour grading.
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
fragment float4 tween_fragment_rgb(VOut in [[stage_in]], texture2d<float> frame [[texture(0)]],
                                   constant float &sharpen [[buffer(1)]],
                                   constant ColourParams &colour [[buffer(2)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float3 rgb = frame.sample(s, in.uv).rgb;
    if (sharpen > 0.001) {
        float2 texel = 1.0 / float2(frame.get_width(), frame.get_height());
        float3 around = frame.sample(s, in.uv + float2(0.0, -texel.y)).rgb
                      + frame.sample(s, in.uv + float2(0.0,  texel.y)).rgb
                      + frame.sample(s, in.uv + float2(-texel.x, 0.0)).rgb
                      + frame.sample(s, in.uv + float2( texel.x, 0.0)).rgb;
        rgb = saturate(rgb + sharpen * (4.0 * rgb - around));
    }
    rgb = tween_grade(rgb, colour);
    return float4(rgb, 1);
}
