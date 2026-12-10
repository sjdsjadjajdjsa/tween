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
    float pop;             // colour pop: greens, cyans and pinks louder, olive foliage greener; 0 = off
};

// A cheap hash for ordered dither. Banding comes from 8-bit rounding on smooth gradients (skies, fog,
//  fade-outs); one least-significant-bit of noise breaks the steps without touching the picture elsewhere.
static inline float tween_noise(float2 uv) {
    float n = fract(sin(dot(uv, float2(12.9898, 78.233))) * 43758.5453);
    return n - 0.5;
}

// OKLab (Björn Ottosson, public domain maths): lightness and colour kept apart, so colour can be raised
// without the picture getting brighter or a red turning orange. Works on linear light.
static inline float3 tween_oklab(float3 lin) {
    float l = dot(lin, float3(0.4122214708, 0.5363325363, 0.0514459929));
    float m = dot(lin, float3(0.2119034982, 0.6806995451, 0.1073969566));
    float s = dot(lin, float3(0.0883024619, 0.2817188376, 0.6299787005));
    float3 c = pow(max(float3(l, m, s), 0.0), 1.0 / 3.0);
    return float3(dot(c, float3(0.2104542553, 0.7936177850, -0.0040720468)),
                  dot(c, float3(1.9779984951, -2.4285922050, 0.4505937099)),
                  dot(c, float3(0.0259040371, 0.7827717662, -0.8086757660)));
}

static inline float3 tween_linear_from_oklab(float3 lab) {
    float3 c = float3(lab.x + 0.3963377774 * lab.y + 0.2158037573 * lab.z,
                      lab.x - 0.1055613458 * lab.y - 0.0638541728 * lab.z,
                      lab.x - 0.0894841775 * lab.y - 1.2914855480 * lab.z);
    c = c * c * c;
    return float3(dot(c, float3(4.0767416621, -3.3077115913, 0.2309699292)),
                  dot(c, float3(-1.2684380046, 2.6097574011, -0.3413193965)),
                  dot(c, float3(-0.0041960863, -0.7034186147, 1.7076147010)));
}

// 1 at `centre` (degrees), easing to 0 at `reach` degrees either side, the way round the circle that's shorter.
static inline float tween_hue_window(float h, float centre, float reach) {
    float d = abs(fmod(h - centre + 540.0, 360.0) - 180.0);
    return d >= reach ? 0.0 : 0.5 + 0.5 * cos(3.14159265 * d / reach);
}

// `pixel` is the screen (or recording) pixel the colour lands on: the dither must vary across the picture,
// or a flat band gets the same offset everywhere and keeps its steps.
//
// The grade (2026-12-09 rework), built to keep the game's own colours and only push them the way asked:
// - Warmth is a white balance in linear light, rescaled so brightness doesn't change.
// - Contrast is an S-curve on OKLab lightness: black stays black and white stays white, nothing clips.
// - Saturation and vibrance scale OKLab chroma, so hue and lightness stay put. Vibrance lifts dull colours
//   most and leaves already-strong ones and skin tones mostly alone, so faces don't go orange.
// - A colour pushed outside what the screen can show is pulled back toward grey of the same lightness
//   instead of being clipped, which is what turned bright reds orange and skies cyan.
// Neutral settings skip all of it. This is the exact maths; per pixel, the picture reads it from a LUT
// (`tween_build_lut`), built once when a setting changes, because running it per pixel costs ~0.5 ms a frame.
static inline float3 tween_grade_colour(float3 rgb, ColourParams c) {
    bool grading = c.temperature != 0.0 || c.contrast != 0.0 || c.saturation != 1.0 || c.vibrance != 0.0
        || c.pop != 0.0;
    if (grading) {
        float3 lin = pow(max(rgb, 0.0), 2.2);
        if (c.temperature != 0.0) {
            float y = dot(lin, float3(0.2126, 0.7152, 0.0722));
            lin *= float3(1.0 + 0.12 * c.temperature, 1.0, 1.0 - 0.12 * c.temperature);
            float y2 = dot(lin, float3(0.2126, 0.7152, 0.0722));
            lin *= y2 > 1e-5 ? y / y2 : 1.0;
        }
        float3 lab = tween_oklab(lin);
        float originalL = lab.x;
        float chroma = length(lab.yz);
        if (c.contrast != 0.0) {
            // Eased off on intense colours (neon, signs): lifting their lightness leaves no room for their
            // colour, and they come out paler instead of punchier.
            float amount = c.contrast * (1.0 - 0.8 * smoothstep(0.12, 0.25, chroma));
            // The S-curve turns around mid-grey (OKLab lightness ~0.6, a 50 % grey on screen), so the picture
            // gets punchier without getting brighter or darker overall.
            const float k = 1.357;   // log(0.5) / log(0.6): moves 0.6 to 0.5, where the curve turns
            float u = pow(saturate(lab.x), k);
            float curve = u * u * (3.0 - 2.0 * u);
            u = amount > 0.0 ? mix(u, curve, amount) : mix(u, 2.0 * u - curve, -amount);
            lab.x = pow(saturate(u), 1.0 / k);
        }
        float gain = c.saturation;
        if (c.vibrance != 0.0 && chroma > 1e-5) {
            // Skin sits around 55° in OKLab's a/b plane: vibrance does a third as much there.
            float skin = smoothstep(0.80, 0.95, dot(lab.yz / chroma, float2(0.574, 0.819)));
            gain += c.vibrance * (1.0 - smoothstep(0.0, 0.20, chroma)) * (1.0 - 0.65 * skin);
        }
        if (c.pop != 0.0 && chroma > 1e-5) {
            // Colour pop (2026-12-10, CJ: GTA 6 is warm and its trees olive; wanted greens, pinks and cyans to pop).
            // By hue in OKLab's a/b plane. Measured on CJ's screenshots: GTA's foliage sits at ~90-130° (olive,
            // yellow-green) with little colour (chroma ~0.05), its greys are neutral (no cast to undo). So:
            // foliage turns toward true green and gets louder; greens ~150°, cyans and sea ~215°, pinks and
            // magentas ~345° get louder; sky blue a little. Wood, sand, reds, oranges and skin (~20-80°) and
            // strong yellows (taxis, signs: as yellow as foliage but far more colourful) are left alone. Near-greys
            // get nothing, so noise and grey walls don't pick up colour.
            float h = atan2(lab.z, lab.y) * 57.29578;
            float leafy = tween_hue_window(h, 115.0, 32.0) * (1.0 - smoothstep(0.09, 0.14, chroma));
            float picked = 0.60 * leafy + 0.60 * tween_hue_window(h, 150.0, 40.0)
                         + 0.50 * tween_hue_window(h, 215.0, 45.0) + 0.55 * tween_hue_window(h, 345.0, 40.0)
                         + 0.20 * tween_hue_window(h, 262.0, 30.0);
            float coloured = smoothstep(0.012, 0.04, chroma);
            gain *= 1.0 + c.pop * picked * coloured;
            float turn = c.pop * 18.0 * leafy * coloured / 57.29578;
            float2 ab = lab.yz;
            lab.yz = float2(ab.x * cos(turn) - ab.y * sin(turn), ab.x * sin(turn) + ab.y * cos(turn));
        }
        gain = max(gain, 0.0);
        lin = tween_linear_from_oklab(float3(lab.x, lab.yz * gain));
        // Past what the screen can show: find the most colour that still fits, at the same hue and lightness
        // (a short search, only for those pixels). Never less colour than the game's own when raising it.
        if (any(lin > 1.003) || any(lin < -0.003)) {
            float lo = min(gain, 1.0);
            float3 test = tween_linear_from_oklab(float3(lab.x, lab.yz * lo));
            // Contrast moved this colour's lightness to where its own colour no longer fits (bright cyan, neon):
            // keep its colour and take back as little of the lightness change as needed.
            if (any(test > 1.003) || any(test < -0.003)) {   // some slack: float maths lands a hair past the edge
                float keep = 0.0, move = 1.0;
                for (int i = 0; i < 5; i++) {
                    float t = 0.5 * (keep + move);
                    float3 m = tween_linear_from_oklab(float3(mix(originalL, lab.x, t), lab.yz * lo));
                    if (any(m > 1.003) || any(m < -0.003)) { move = t; } else { keep = t; }
                }
                lab.x = mix(originalL, lab.x, keep);
            }
            float hi = gain;
            for (int i = 0; i < 6; i++) {
                float mid = 0.5 * (lo + hi);
                float3 m = tween_linear_from_oklab(float3(lab.x, lab.yz * mid));
                if (any(m > 1.0) || any(m < 0.0)) { hi = mid; } else { lo = mid; }
            }
            lin = tween_linear_from_oklab(float3(lab.x, lab.yz * lo));
        }
        rgb = pow(saturate(lin), 1.0 / 2.2);
    }
    return saturate(rgb);
}

// 33 points a side: the grade is smooth, so the GPU's own blending between points matches it to well
// under one 8-bit step.
constant float kLutSize = 33.0;

kernel void tween_build_lut(texture3d<float, access::write> lut [[texture(0)]],
                            constant ColourParams &c [[buffer(0)]],
                            uint3 gid [[thread_position_in_grid]]) {
    if (any(gid >= uint3(uint(kLutSize)))) { return; }
    float3 rgb = float3(gid) / (kLutSize - 1.0);
    lut.write(float4(tween_grade_colour(rgb, c), 1.0), gid);
}

static inline bool tween_grading(constant ColourParams &c) {
    return c.temperature != 0.0 || c.contrast != 0.0 || c.saturation != 1.0 || c.vibrance != 0.0 || c.pop != 0.0;
}

// The grade as the picture gets it: one LUT read (skipped when neutral), then the deband dither.
static inline float3 tween_grade(float3 rgb, float2 pixel, constant ColourParams &c, texture3d<float> lut) {
    rgb = saturate(rgb);
    if (tween_grading(c)) {
        constexpr sampler ls(filter::linear, address::clamp_to_edge);
        rgb = lut.sample(ls, rgb * ((kLutSize - 1.0) / kLutSize) + 0.5 / kLutSize).rgb;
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

static inline half3 tween_grade_half(half3 rgb, float2 pixel, constant ColourParams &c, texture3d<float> lut) {
    return half3(tween_grade(float3(rgb), pixel, c, lut));
}

fragment half4 tween_fragment_nv12(VOut in [[stage_in]],
                                   texture2d<half> luma [[texture(0)]],
                                   texture2d<half> chroma [[texture(1)]],
                                   constant float &sharpen [[buffer(1)]],
                                   constant ColourParams &colour [[buffer(2)]],
                                   texture3d<float> lut [[texture(3)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    half y = tween_sharpen_half(luma, s, in.uv, half(sharpen));
    half2 cbcr = chroma.sample(s, in.uv).rg;
    y = (y - half(16.0 / 255.0)) * half(255.0 / 219.0);
    cbcr = (cbcr - half(128.0 / 255.0)) * half(255.0 / 224.0);
    half3 rgb = half3(y + 1.5748h * cbcr.y,
                      y - 0.1873h * cbcr.x - 0.4681h * cbcr.y,
                      y + 1.8556h * cbcr.x);
    rgb = tween_grade_half(rgb, in.position.xy, colour, lut);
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
                                    constant ColourParams &colour [[buffer(2)]],
                                    texture3d<float> lut [[texture(3)]]) {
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
    rgb = tween_grade(rgb, in.position.xy, colour, lut);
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
                                   constant ColourParams &colour [[buffer(2)]],
                                   texture3d<float> lut [[texture(3)]]) {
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
    rgb = tween_grade(rgb, in.position.xy, colour, lut);
    return float4(rgb, 1);
}

// MARK: - Recording (Record and Record Compare)

// One pixel of the card's NV12 as the screen shows it: brightness sharpened, the block's shared colour
// sample, graded. `cbcr` is read once per 2x2 block, exactly at its own sample, so nothing is blurred.
static inline float3 tween_shown(texture2d<float> luma, sampler s, float2 uv, float2 pixel, float2 cbcr,
                                 float sharpen, constant ColourParams &colour, texture3d<float> lut) {
    float y = (tween_sharpen(luma, s, uv, sharpen) - 16.0 / 255.0) * (255.0 / 219.0);
    float2 c = (cbcr - 128.0 / 255.0) * (255.0 / 224.0);
    float3 rgb = float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x);
    return tween_grade(saturate(rgb), pixel, colour, lut);
}

// The same pixel with nothing applied: the original side of Record Compare.
static inline float3 tween_shown_raw(texture2d<float> luma, sampler s, float2 uv, float2 cbcr) {
    float y = (luma.sample(s, uv).r - 16.0 / 255.0) * (255.0 / 219.0);
    float2 c = (cbcr - 128.0 / 255.0) * (255.0 / 224.0);
    return saturate(float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x));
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
                          texture3d<float> lut [[texture(7)]],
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
            // The original side is the card's picture untouched (no look, sharpening or deband), as in the
            // live Compare; the right side, and a plain Record, are what Tween shows.
            float3 rgb = left ? tween_shown_raw(leftY, s, src, cbcr)
                              : tween_shown(rightY, s, src, float2(px), cbcr, params.y, colour, lut);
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

// MARK: - Still guard
// What stayed put between the two real frames (the phone, the map, a notification, the crosshair) is copied
// from the real frame into the generated one, so the model's guesswork can't make it shake.
// Pass 1 (once per real pair): per pixel, how long it has stayed the same (history, in pairs), and per 8x8
// block the largest change. Pass 2: each block's largest change over its neighbours (`radius` blocks), so a
// block only counts as still when nothing near it moved either. Pass 3 (per generated frame): blend.

struct StillParams {
    float blockThreshold;   // a block is still below this change (0...1), fully moving at twice it
    int radius;             // neighbour blocks that must be still too
    float pixelThreshold;   // per-pixel version, for small things (the crosshair); 0 = off
    float structure;        // per-pixel only where the real frame has detail, never on flat areas
    int persistence;        // ... and only after staying the same for this many pairs in a row
    int minStill;           // ... with at least this many of its 3x3 neighbours still as well
};

kernel void tween_still_pixels(texture2d<float, access::read> prevY [[texture(0)]],
                               texture2d<float, access::read> curY [[texture(1)]],
                               texture2d<float, access::read> prevC [[texture(2)]],
                               texture2d<float, access::read> curC [[texture(3)]],
                               texture2d<uint, access::read> historyIn [[texture(4)]],
                               texture2d<uint, access::write> historyOut [[texture(5)]],
                               constant StillParams &p [[buffer(0)]],
                               uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= curY.get_width() || gid.y >= curY.get_height()) { return; }
    float dy = abs(curY.read(gid).r - prevY.read(gid).r);
    float2 dc = abs(curC.read(gid / 2).rg - prevC.read(gid / 2).rg);
    float d = max(dy, max(dc.x, dc.y));
    uint h = historyIn.read(gid).r;
    historyOut.write(uint4(d < p.pixelThreshold ? min(h + 1, 250u) : 0u), gid);
}

kernel void tween_still_blocks(texture2d<float, access::read> prevY [[texture(0)]],
                               texture2d<float, access::read> curY [[texture(1)]],
                               texture2d<float, access::read> prevC [[texture(2)]],
                               texture2d<float, access::read> curC [[texture(3)]],
                               texture2d<float, access::write> blocks [[texture(4)]],
                               uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= blocks.get_width() || gid.y >= blocks.get_height()) { return; }
    uint2 size = uint2(curY.get_width(), curY.get_height());
    float d = 0, lo = 1, hi = 0;
    for (uint y = 0; y < 8; y++) {
        for (uint x = 0; x < 8; x++) {
            uint2 q = min(gid * 8 + uint2(x, y), size - 1);
            float v = curY.read(q).r;
            d = max(d, abs(v - prevY.read(q).r));
            lo = min(lo, v); hi = max(hi, v);
        }
    }
    uint2 csize = uint2(curC.get_width(), curC.get_height());
    for (uint y = 0; y < 4; y++) {
        for (uint x = 0; x < 4; x++) {
            uint2 q = min(gid * 4 + uint2(x, y), csize - 1);
            float2 c = abs(curC.read(q).rg - prevC.read(q).rg);
            d = max(d, max(c.x, c.y));
        }
    }
    blocks.write(float4(d, hi - lo, 0, 0), gid);   // r: largest change, g: detail in the real frame
}

kernel void tween_still_spread(texture2d<float, access::read> blocks [[texture(0)]],
                               texture2d<float, access::write> spread [[texture(1)]],
                               constant StillParams &p [[buffer(0)]],
                               device atomic_uint *stillBlocks [[buffer(1)]],
                               uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(blocks.get_width(), blocks.get_height());
    if (int(gid.x) >= size.x || int(gid.y) >= size.y) { return; }
    float d = 0;
    for (int y = -p.radius; y <= p.radius; y++) {
        for (int x = -p.radius; x <= p.radius; x++) {
            int2 q = clamp(int2(gid) + int2(x, y), int2(0), size - 1);
            d = max(d, blocks.read(uint2(q)).r);
        }
    }
    spread.write(float4(d), gid);
    if (d < p.blockThreshold) { atomic_fetch_add_explicit(stillBlocks, 1, memory_order_relaxed); }
}

// How much of the real frame a generated pixel takes (0 = the model's, 1 = the real one).
static inline float tween_still_weight(float2 uv, texture2d<float, access::sample> spread,
                                       texture2d<float, access::sample> blocks,
                                       texture2d<uint, access::read> history, texture2d<float, access::read> curY,
                                       constant StillParams &p) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float w = 1.0 - smoothstep(p.blockThreshold, 2.0 * p.blockThreshold, spread.sample(s, uv).r);
    if (p.pixelThreshold > 0 && w < 1.0) {
        int2 size = int2(curY.get_width(), curY.get_height());
        int2 c = clamp(int2(uv * float2(size)), int2(0), size - 1);
        if (int(history.read(uint2(c)).r) >= p.persistence) {
            int still = 0;
            for (int y = -1; y <= 1; y++) {
                for (int x = -1; x <= 1; x++) {
                    uint2 q = uint2(clamp(c + int2(x, y), int2(0), size - 1));
                    still += int(history.read(q).r) >= p.persistence ? 1 : 0;
                }
            }
            // Detail is judged over the 8x8 area, so a small flat mark (the inside of a dot) counts, while a
            // flat stretch of sky never does: there a thin thing passing through keeps its in-between position.
            if (still >= p.minStill) { w = max(w, smoothstep(p.structure, 2.0 * p.structure, blocks.sample(s, uv).g)); }
        }
    }
    return w;
}

// One thread per chroma sample of the generated frame: its four luma pixels and the chroma between them.
kernel void tween_still_apply(texture2d<float, access::read_write> midY [[texture(0)]],
                              texture2d<float, access::read_write> midC [[texture(1)]],
                              texture2d<float, access::sample> curY [[texture(2)]],
                              texture2d<float, access::sample> curC [[texture(3)]],
                              texture2d<float, access::sample> spread [[texture(4)]],
                              texture2d<uint, access::read> history [[texture(5)]],
                              texture2d<float, access::read> curYRead [[texture(6)]],
                              texture2d<float, access::sample> blocks [[texture(7)]],
                              constant StillParams &p [[buffer(0)]],
                              uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= midC.get_width() || gid.y >= midC.get_height()) { return; }
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 lumaSize = float2(midY.get_width(), midY.get_height());
    float wc = 0;
    for (uint y = 0; y < 2; y++) {
        for (uint x = 0; x < 2; x++) {
            uint2 l = gid * 2 + uint2(x, y);
            if (l.x >= uint(lumaSize.x) || l.y >= uint(lumaSize.y)) { continue; }
            float2 uv = (float2(l) + 0.5) / lumaSize;
            float w = tween_still_weight(uv, spread, blocks, history, curYRead, p);
            wc = max(wc, w);
            if (w > 0.001) { midY.write(float4(mix(midY.read(l).r, curY.sample(s, uv).r, w)), l); }
        }
    }
    if (wc > 0.001) {
        float2 uv = (float2(gid) + 0.5) / float2(midC.get_width(), midC.get_height());
        float2 c = mix(midC.read(gid).rg, curC.sample(s, uv).rg, wc);
        midC.write(float4(c, 0, 0), gid);
    }
}
