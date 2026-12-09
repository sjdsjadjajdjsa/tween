#include <metal_stdlib>
using namespace metal;

// Record Compare: one 1080p frame whose left half is the original picture and whose right half is
// the Neural one, at the same moment in the game. An overlay (divider + labels, drawn once on the
// CPU) goes on top.

struct CompareOut {
    float4 position [[position]];
    float2 uv;
};

vertex CompareOut compare_vertex(uint vid [[vertex_id]]) {
    const float2 pos[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    const float2 uv[4]  = { float2(0, 1),   float2(1, 1),  float2(0, 0),  float2(1, 0) };
    CompareOut out;
    out.position = float4(pos[vid], 0, 1);
    out.uv = uv[vid];
    return out;
}

static float3 nv12(texture2d<float> luma, texture2d<float> chroma, float2 uv) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float y = (luma.sample(s, uv).r - 16.0 / 255.0) * (255.0 / 219.0);
    float2 c = (chroma.sample(s, uv).rg - 128.0 / 255.0) * (255.0 / 224.0);
    return saturate(float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x));
}

fragment float4 compare_fragment(CompareOut in [[stage_in]],
                                 texture2d<float> leftY [[texture(0)]], texture2d<float> leftC [[texture(1)]],
                                 texture2d<float> rightY [[texture(2)]], texture2d<float> rightC [[texture(3)]],
                                 texture2d<float> overlay [[texture(4)]]) {
    // Classic split-screen: one picture, cut down the middle. The left half of the output is the left half
    // of the original frame, the right half is the right half of the generated one, both at full size, so
    // the scene lines up across the divider. (Fitting each WHOLE frame into a half squeezed it to 56 % of
    // its width - a 16:9 frame in a 960-wide slot - which is what v1.0 shipped by mistake.)
    float3 rgb = in.uv.x < 0.5 ? nv12(leftY, leftC, in.uv) : nv12(rightY, rightC, in.uv);
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float4 o = overlay.sample(s, in.uv);          // premultiplied
    return float4(rgb * (1 - o.a) + o.rgb, 1);
}

// Record: the picture exactly as shown (real and generated frames, at the rate they were shown),
// full size, no labels. Uses the "right" input, which is always what was on screen.
fragment float4 clip_fragment(CompareOut in [[stage_in]],
                              texture2d<float> shownY [[texture(2)]], texture2d<float> shownC [[texture(3)]]) {
    return float4(nv12(shownY, shownC, in.uv), 1);
}
