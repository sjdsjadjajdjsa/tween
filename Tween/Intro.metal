#include <metal_stdlib>
using namespace metal;

// The loading screen: a dark galaxy sky where drops of glossy liquid drift, melt together into the
// Tween mark (two drops, frame and frame, joined by a small one in between), then melt open into
// the picture. "Clear water" (CJ's pick, 2026-12-09): colourless drops on a deep blue-black sky,
// lit by a cool white with a faint warm edge.

struct IntroUniforms {
    float2 size;   // drawable size in pixels
    float time;    // seconds since the intro started
    float form;    // 0 → 1: drops gather into the mark
    float open;    // 0 → 1: the mark melts open and the picture shows through
};

struct IntroOut { float4 position [[position]]; };

vertex IntroOut intro_vertex(uint vid [[vertex_id]]) {
    const float2 pos[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    IntroOut o;
    o.position = float4(pos[vid], 0, 1);
    return o;
}

// MARK: - Helpers

static float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

static float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    float a = hash21(i), b = hash21(i + float2(1, 0));
    float c = hash21(i + float2(0, 1)), d = hash21(i + float2(1, 1));
    float2 u = f * f * (3 - 2 * f);
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

static float fbm(float2 p) {
    float v = 0, a = 0.5;
    for (int i = 0; i < 5; i++) {
        v += a * noise(p);
        p = p * 2.03 + float2(17.1, 9.2);
        a *= 0.5;
    }
    return v;
}

static float easeInOut(float x) {
    x = saturate(x);
    return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3.0) / 2;
}

static float easeOut(float x) { x = saturate(x); return 1 - pow(1 - x, 3.0); }

constant float3 frost  = float3(0.933, 0.953, 0.980);
constant float3 mist   = float3(0.812, 0.878, 0.961);
constant float3 warm   = float3(1.000, 0.945, 0.878);

/// The liquid's faint colour: three near-whites cycling slowly, so the drops never look flat grey.
static float3 shimmer(float phase) {
    float3 w = 0.5 + 0.5 * cos(phase - float3(0, 2.094, 4.189));
    w = w * w;
    return (frost * w.x + mist * w.y + warm * w.z) / (w.x + w.y + w.z);
}

// MARK: - The liquid

constant int dropCount = 8;

/// Distance from the middle, with a slow liquid wobble so the opening edge isn't a perfect circle.
/// Noise is read around a circle (not by angle) so there's no seam where the angle wraps.
static float ringDistance(float2 p, float t, float open) {
    float2 dir = normalize(p + float2(1e-5, 0));
    float wobble = (fbm(dir * 1.4 + float2(t * 0.35, -t * 0.25)) - 0.5) * 0.08 * sin(3.14159 * saturate(open));
    return length(p) + wobble;
}

/// Distance to the edge of the liquid (negative inside). `p` is in units of the window's shorter side.
static float liquid(float2 p, float t, float form, float open, float reach) {
    // Where each drop wanders before it's called home, and where it ends up in the mark.
    const float2 wander[dropCount] = {
        float2(-0.42,  0.10), float2( 0.30,  0.14), float2(-0.18, -0.16), float2( 0.50, -0.08),
        float2( 0.05,  0.24), float2(-0.58, -0.10), float2( 0.20, -0.22), float2(-0.30,  0.26)
    };
    const float2 home[dropCount] = {
        float2(-0.165, 0), float2(0.165, 0), float2(0, 0), float2(-0.17, 0.01),
        float2(0.17, -0.01), float2(-0.15, -0.012), float2(0.15, 0.012), float2(0, 0)
    };
    const float rWander[dropCount] = { 0.090, 0.100, 0.060, 0.050, 0.055, 0.040, 0.045, 0.035 };
    const float rHome[dropCount]   = { 0.088, 0.088, 0.048, 0.040, 0.040, 0.030, 0.030, 0.000 };

    // Soft union of every drop: a sum of exponentials is smooth everywhere (no creases where drops
    // meet or overlap), so the light glides across the joins like it does on real water.
    const float soft = 0.040;
    float sum = 0.0;
    for (int i = 0; i < dropCount; i++) {
        float fi = float(i);
        // Slow drift, each drop on its own rhythm.
        float2 drift = float2(sin(t * (0.45 + 0.07 * fi) + fi * 1.7),
                              cos(t * (0.38 + 0.05 * fi) + fi * 2.3)) * float2(0.06, 0.04);
        // Drops come home one after another, not all at once.
        float k = easeInOut(form * 1.3 - fi * 0.04);
        float2 c = mix(wander[i] + drift, home[i], k);
        // Once formed, the mark breathes a little so it never looks frozen.
        c += float2(sin(t * 1.3 + fi), cos(t * 1.1 + fi * 1.4)) * 0.004 * k;
        float r = mix(rWander[i], rHome[i], k);
        // Melting open: the drops are carried outward into the ring and drain into it.
        float carry = easeOut(open) * reach * 0.8;
        c += normalize(c + float2(1e-4, 0)) * carry * step(0.02, length(c));
        r *= 1 - smoothstep(0.0, 0.22, open);
        if (r > 0.0005) {
            // Round on top, not a cone: near the edge this is exp(-(distance to edge) / soft),
            // and at the centre it flattens, so even a small drop has no point in the middle.
            float2 q = p - c;
            sum += exp(-(dot(q, q) - r * r) / (2.0 * r * soft));
        }
    }

    // Melting open: a ring of liquid grows from the middle of the mark and spreads past the edges.
    if (open > 0) {
        float len = ringDistance(p, t, open);
        float R = reach * easeOut(open);
        float w = mix(0.06, 0.010, easeOut(open)) * smoothstep(0.0, 0.06, open) * (1 - smoothstep(0.85, 1.0, open));
        sum += exp(-(abs(len - R) - w) / soft);
    }
    return -soft * log(max(sum, 1e-30));
}

/// How far the picture shows through: 0 = covered, 1 = fully open.
static float hole(float2 p, float t, float open, float px, float reach) {
    if (open <= 0) return 0;
    float len = ringDistance(p, t, open);
    float R = reach * easeOut(open);
    return 1 - smoothstep(R - px * 2, R, len);
}

// MARK: - The sky

static float cloud(float2 p, float2 c, float2 r) { float2 q = (p - c) / r; return exp(-dot(q, q)); }

static float3 sky(float2 p, float2 uv, float t, bool stars = true) {
    float3 col = mix(float3(0.055, 0.078, 0.125), float3(0.016, 0.020, 0.027), uv.y);   // #0e1420 → #040507

    // Nebula clouds, drifting slowly.
    float n = fbm(p * 1.8 + float2(t * 0.015, -t * 0.01));
    float n2 = fbm(p * 3.1 - float2(t * 0.01, t * 0.012) + 7.0);
    col += float3(0.290, 0.435, 0.647) * 0.20 * cloud(p, float2(-0.38 + 0.03 * sin(t * 0.2), 0.12), float2(0.55, 0.28)) * (0.45 + n);
    col += float3(0.690, 0.478, 0.314) * 0.09 * cloud(p, float2(0.48 - 0.03 * sin(t * 0.18), -0.04), float2(0.5, 0.26)) * (0.4 + n2);
    col += float3(0.498, 0.651, 0.839) * 0.10 * cloud(p, float2(0.12, 0.26), float2(0.4, 0.18)) * (0.5 + n);

    // Stars, two layers; a few twinkle.
    for (int layer = 0; layer < (stars ? 2 : 0); layer++) {
        float scale = layer == 0 ? 22.0 : 48.0;
        float2 g = p * scale;
        float2 cell = floor(g);
        float h = hash21(cell + float(layer) * 31.7);
        if (h > (layer == 0 ? 0.955 : 0.93)) {
            float2 star = cell + 0.2 + 0.6 * float2(hash21(cell + 3.1), hash21(cell + 7.7));
            float dist = length(g - star);
            float twinkle = 0.55 + 0.45 * sin(t * (1.2 + 2.5 * h) + h * 40.0);
            float bright = (layer == 0 ? 0.85 : 0.4) * twinkle;
            col += float3(0.92, 0.94, 1.0) * bright * (exp(-dist * dist * 40.0) + 0.12 * exp(-dist * 6.0));
        }
    }
    return col;
}

/// Height of the liquid above the sky: a round profile that rises from the edge and flattens on top.
static float dome(float d) {
    const float R = 0.085;
    float x = saturate(-d / R);
    return R * sqrt(x * (2.0 - x));
}

// MARK: - Putting it together

fragment float4 intro_fragment(IntroOut in [[stage_in]], constant IntroUniforms &u [[buffer(0)]]) {
    float minSide = min(u.size.x, u.size.y);
    float2 uv = in.position.xy / u.size;                              // 0..1, y down
    float2 p = (in.position.xy - u.size * 0.5) / minSide;
    p.y = -p.y;                                                       // y up
    float px = 1.0 / minSide;
    float t = u.time;
    float reach = length(u.size * 0.5) / minSide + 0.15;   // past the far corners

    float3 col = sky(p, uv, t);

    // Liquid surface: a smooth dome over the liquid's outline, lit like a drop of water.
    float d = liquid(p, t, u.form, u.open, reach);
    float e = 2.5 * px;
    float hC = dome(d);
    float2 grad = float2(dome(liquid(p + float2(e, 0), t, u.form, u.open, reach)) - dome(liquid(p - float2(e, 0), t, u.form, u.open, reach)),
                         dome(liquid(p + float2(0, e), t, u.form, u.open, reach)) - dome(liquid(p - float2(0, e), t, u.form, u.open, reach))) / (2 * e);
    float3 n = normalize(float3(-grad, 1.0));
    float depth = saturate(hC / 0.07);

    float3 L = normalize(float3(-0.5, 0.6, 0.62));
    float3 V = float3(0, 0, 1);
    float3 H = normalize(L + V);
    float nh = max(dot(n, H), 0.0);
    // The sharp highlight sits on the round tops only: in the low joins between drops it would
    // break into stray glints.
    float spec = pow(nh, 140.0) * 1.4 * smoothstep(0.45, 0.85, depth) + pow(nh, 18.0) * 0.10;
    // Soft second light from below-right, the way a window reflects in a bead of water.
    float rim2 = pow(max(dot(n, normalize(float3(0.55, -0.6, 0.45))), 0.0), 24.0) * 0.35;
    float fresnel = pow(1 - n.z, 2.5);

    float phase = dot(p, float2(1.4, 0.9)) * 1.2 + t * 0.40;   // slow colour drift
    float3 tint = shimmer(phase);
    // Seen through the liquid: the nebula only. Refracted stars broke into glints in the joins.
    float3 behind = sky(p - n.xy * 0.12, uv + float2(n.x, -n.y) * 0.06, t, false);
    float3 liquidCol = behind * mix(float3(1.0), tint, 0.18) * 1.25
                     + tint * 0.10 * depth
                     + float3(1.0) * (spec + rim2)
                     + shimmer(phase + 2.0) * fresnel * 0.60;
    // A soft glow where the liquid meets the sky.
    col += shimmer(phase) * exp(-max(d, 0.0) * 22.0) * 0.12;

    float liquidA = 1 - smoothstep(-px, px, d);
    float coverA = 1 - hole(p, t, u.open, px, reach);

    // Fade in from black over the first moment.
    float fadeIn = smoothstep(0.0, 0.4, t);

    // Premultiplied: where the hole is open the picture underneath shows through.
    float3 rgb = (col * coverA * (1 - liquidA) + liquidCol * liquidA) * fadeIn;
    float a = coverA * (1 - liquidA) + liquidA;
    return float4(rgb, a);
}
