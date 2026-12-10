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

// `pixel` is the screen (or recording) pixel the colour lands on: the dither must vary across the picture,
// or a flat band gets the same offset everywhere and keeps its steps.
static inline float3 tween_grade(float3 rgb, float2 pixel, constant ColourParams &c) {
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
        rgb = saturate(rgb + tween_noise(pixel) * (c.dither / 255.0));
    }
    return saturate(rgb);
}

static inline half tween_sharpen_half(texture2d<half> luma, sampler s, float2 uv, half amount) {
    half y = luma.sample(s, uv).r;
    if (amount <= 0.001h) { return y; }
    float2 texel = 1.0 / float2(luma.get_width(), luma.get_height());
    half around = luma.sample(s, uv + float2(0.0, -texel.y)).r
                + luma.sample(s, uv + float2(0.0,  texel.y)).r
                + luma.sample(s, uv + float2(-texel.x, 0.0)).r
                + luma.sample(s, uv + float2( texel.x, 0.0)).r;
    return saturate(y + amount * (4.0h * y - around));
}

static inline half3 tween_grade_half(half3 rgb, float2 pixel, constant ColourParams &c) {
    if (c.temperature != 0.0) {
        half t = half(c.temperature);
        rgb.r *= 1.0h + 0.15h * t;
        rgb.b *= 1.0h - 0.15h * t;
    }
    if (c.contrast != 0.0) {
        rgb = saturate((rgb - 0.5h) * (1.0h + half(c.contrast)) + 0.5h);
    }
    half saturation = half(c.saturation);
    if (c.vibrance != 0.0) {
        half highest = max(max(rgb.r, rgb.g), rgb.b);
        half lowest = min(min(rgb.r, rgb.g), rgb.b);
        half existing = highest <= 0.0001h ? 0.0h : (highest - lowest) / highest;
        saturation += half(c.vibrance) * (1.0h - existing);
    }
    if (saturation != 1.0h) {
        half luma = dot(rgb, half3(0.2126h, 0.7152h, 0.0722h));
        rgb = mix(half3(luma), rgb, saturation);
    }
    if (c.dither > 0.0) {
        rgb = saturate(rgb + half(tween_noise(pixel) * (c.dither / 255.0)));
    }
    return saturate(rgb);
}

fragment half4 tween_fragment_nv12(VOut in [[stage_in]],
                                   texture2d<half> luma [[texture(0)]],
                                   texture2d<half> chroma [[texture(1)]],
                                   constant float &sharpen [[buffer(1)]],
                                   constant ColourParams &colour [[buffer(2)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    half y = tween_sharpen_half(luma, s, in.uv, half(sharpen));
    half2 cbcr = chroma.sample(s, in.uv).rg;
    y = (y - half(16.0 / 255.0)) * half(255.0 / 219.0);
    cbcr = (cbcr - half(128.0 / 255.0)) * half(255.0 / 224.0);
    half3 rgb = half3(y + 1.5748h * cbcr.y,
                      y - 0.1873h * cbcr.x - 0.4681h * cbcr.y,
                      y + 1.8556h * cbcr.x);
    rgb = tween_grade_half(rgb, in.position.xy, colour);
    return half4(saturate(rgb), 1.0h);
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
    rgb = tween_grade(rgb, in.position.xy, colour);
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
    rgb = tween_grade(rgb, in.position.xy, colour);
    return float4(rgb, 1);
}

// MARK: - Recording (Record and Record Compare)

// One pixel of the card's NV12 as the screen shows it: brightness sharpened, the block's shared colour
// sample, graded. `cbcr` is read once per 2x2 block, exactly at its own sample, so nothing is blurred.
static inline float3 tween_shown(texture2d<float> luma, sampler s, float2 uv, float2 pixel, float2 cbcr,
                                 float sharpen, constant ColourParams &colour) {
    float y = (tween_sharpen(luma, s, uv, sharpen) - 16.0 / 255.0) * (255.0 / 219.0);
    float2 c = (cbcr - 128.0 / 255.0) * (255.0 / 224.0);
    float3 rgb = float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x);
    return tween_grade(saturate(rgb), pixel, colour);
}

// Where an output pixel reads from in its 1920x1080 source. Side by side and plain: the same place.
// Stacked (9:16, 1080x1920): each half is 1080x960, filled by the middle 1215x1080 of the frame
// (9:8 of a 16:9 picture = 81/128 of its width), so nothing is squeezed.
static float2 record_source(float2 uv, bool stacked, bool top) {
    if (!stacked) { return uv; }
    float v = top ? uv.y * 2.0 : (uv.y - 0.5) * 2.0;
    return float2(0.5 + (uv.x - 0.5) * (81.0 / 128.0), v);
}

// One thread per 2x2 block of the recording: four luma samples and the chroma sample they share, written
// straight into the encoder's NV12 buffer (BT.709, video range), so the video engine converts nothing.
// With a neutral look and no sharpening the output equals the input (checked by scripts/test.sh).
// `params.x` = 1 for Record Compare: the left half comes from the original frame, the right half from the
// generated one, with the divider and labels (`overlay`, premultiplied) on top. Record is the shown frame.
kernel void record_kernel(texture2d<float> leftY [[texture(0)]], texture2d<float> leftC [[texture(1)]],
                          texture2d<float> rightY [[texture(2)]], texture2d<float> rightC [[texture(3)]],
                          texture2d<float> overlay [[texture(4)]],
                          texture2d<float, access::write> outY [[texture(5)]],
                          texture2d<float, access::write> outC [[texture(6)]],
                          constant float2 &params [[buffer(0)]],
                          constant ColourParams &colour [[buffer(1)]],
                          uint2 gid [[thread_position_in_grid]]) {
    uint2 size = uint2(outY.get_width(), outY.get_height());
    if (gid.x * 2 >= size.x || gid.y * 2 >= size.y) { return; }
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    bool compare = params.x > 0.5;
    bool stacked = params.x > 1.5;
    // A block never straddles the divider (the width, or height, is even), so one side serves all four pixels.
    float2 blockUV = (float2(gid) + 0.5) / float2(size / 2);
    bool left = compare && (stacked ? blockUV.y < 0.5 : blockUV.x < 0.5);   // "left" = the original
    float2 cbcr = left ? leftC.sample(s, record_source(blockUV, stacked, left)).rg
                       : rightC.sample(s, record_source(blockUV, stacked, left)).rg;
    float3 sum = float3(0);
    for (uint j = 0; j < 2; j++) {
        for (uint i = 0; i < 2; i++) {
            uint2 px = gid * 2 + uint2(i, j);
            float2 uv = (float2(px) + 0.5) / float2(size);
            float2 src = record_source(uv, stacked, left);
            float3 rgb = left ? tween_shown(leftY, s, src, float2(px), cbcr, params.y, colour)
                              : tween_shown(rightY, s, src, float2(px), cbcr, params.y, colour);
            if (compare) {
                float4 o = overlay.sample(s, uv);
                rgb = rgb * (1.0 - o.a) + o.rgb;
            }
            float y = dot(rgb, float3(0.2126, 0.7152, 0.0722));
            outY.write(float4(16.0 / 255.0 + y * (219.0 / 255.0)), px);
            sum += rgb;
        }
    }
    float3 rgb = sum * 0.25;
    float y = dot(rgb, float3(0.2126, 0.7152, 0.0722));
    float cb = (rgb.b - y) / 1.8556, cr = (rgb.r - y) / 1.5748;
    outC.write(float4(128.0 / 255.0 + cb * (224.0 / 255.0), 128.0 / 255.0 + cr * (224.0 / 255.0), 0, 0), gid);
}

// Fast Neural: one NV12 plane (Y as r8, CbCr as rg8) resampled to another size, so the model can run at 720p.
// Going down, four bilinear taps a quarter of an output pixel apart average the source like a box filter
// (one tap at 1.5x would skip source pixels and shimmer); going up, one bilinear tap.
kernel void tween_resample(texture2d<float, access::sample> src [[texture(0)]],
                           texture2d<float, access::write> dst [[texture(1)]],
                           uint2 gid [[thread_position_in_grid]]) {
    uint2 size = uint2(dst.get_width(), dst.get_height());
    if (gid.x >= size.x || gid.y >= size.y) { return; }
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 texel = 1.0 / float2(size);
    float2 uv = (float2(gid) + 0.5) * texel;
    float4 c;
    if (src.get_width() > size.x) {
        float2 q = texel * 0.25;
        c = 0.25 * (src.sample(s, uv + float2(-q.x, -q.y)) + src.sample(s, uv + float2(q.x, -q.y))
                  + src.sample(s, uv + float2(-q.x, q.y)) + src.sample(s, uv + float2(q.x, q.y)));
    } else {
        c = src.sample(s, uv);
    }
    dst.write(c, gid);
}
