#include <metal_stdlib>
using namespace metal;

// The opening's picture: the icon's planet at night, the light coming over it, and what is left of the night turning into the
// icon's bird. Everything is drawn from distances, in the icon's own units (168 across its plate, the planet 106.6), so the
// night flows into the bird as one shape and stays sharp at any size. `OpeningTimeline` says when; `OpeningSky` draws it.
struct OpeningUniforms {
    float2 size, center;        // pixels
    float s;                    // pixels to one of the icon's units
    float rise, one, two;       // out of the page; the light's two edges closing on the diagonal
    float morph, tone, plate;   // night into bird; its blue into the icon's grey; the icon's plate
    float turn, light;          // the light from above to the upper left; 1 in the light appearance
};

constant float R = 53.3;

vertex float4 openingVertex(uint id [[vertex_id]]) {
    float2 p = float2(id == 1 ? 3 : -1, id == 2 ? 3 : -1);
    return float4(p, 0, 1);
}

static float birdDistance(texture2d<float> bird, float2 p) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 q = clamp(p, float2(-99), float2(99));
    return bird.sample(smooth, q / 200 + 0.5).r + length(p - q);
}

static float plateDistance(float2 p) {
    float2 q = abs(p) - 84 + 37;
    return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - 37;
}

/// The icon's planet by day, pale at the upper left to blue at the lower right.
static float3 dayColor(float k) {
    float3 a(0.885, 0.945, 1), b(0.745, 0.875, 1), c(0.40, 0.70, 1), d(0.115, 0.555, 1), e(0, 0.485, 0.965);
    return k < 0.22 ? mix(a, b, k / 0.22) : k < 0.5 ? mix(b, c, (k - 0.22) / 0.28) : k < 0.76 ? mix(c, d, (k - 0.5) / 0.26) : mix(d, e, (k - 0.76) / 0.24);
}

/// From day to night through clear blues that only ever get darker. A see-through dark over the pale side would pass through grey.
static float3 dusk(float3 day, float c, float3 night, float light) {
    float3 sky = min(day, mix(day, mix(float3(0.10, 0.46, 0.98), float3(0.27, 0.61, 1), light), 0.8));
    float3 deep = mix(float3(0.045, 0.20, 0.54), float3(0.14, 0.44, 0.93), light);
    return c < 0.34 ? mix(day, sky, smoothstep(0.0, 1.0, c / 0.34)) : c < 0.68 ? mix(sky, deep, (c - 0.34) / 0.34) : mix(deep, night, smoothstep(0.0, 1.0, (c - 0.68) / 0.32));
}

static float4 over(float4 below, float3 color, float alpha) { return float4(color * alpha, alpha) + below * (1 - alpha); }

fragment float4 openingFragment(float4 at [[position]], constant OpeningUniforms &u [[buffer(0)]], texture2d<float> bird [[texture(0)]]) {
    float2 p = (at.xy - u.center) / u.s;
    float aa = 0.75 / u.s, r = length(p);
    float4 out = 0;
    float angle = mix(M_PI_2_F, M_PI_4_F, u.turn);
    float2 dir(cos(angle), sin(angle)), side(-dir.y, dir.x);
    float along = dot(p, dir), across = dot(p, side), lit = r > 0 ? dot(p / r, -dir) : 0;

    // The air on the lit side.
    float depth = mix(4.2, 9.0, u.one) / (u.s < 3 ? 1.0 : min(u.s / 3, 2.4)), facing = smoothstep(-0.35, 0.95, lit);
    float glow = exp(-max(r - R, 0.0) / depth) * facing * (1 - u.plate);
    out = over(out, mix(float3(0.36, 0.68, 1), float3(0.45, 0.72, 1), u.light), r > R - 1.5 ? glow * mix(0.62, 0.42, u.light) : 0);

    // The icon's plate, with a light shadow outside it.
    if (u.plate > 0) {
        float edge = plateDistance(p);
        float shadow = exp(-max(plateDistance(p - float2(0, 2)), 0.0) / 4) * 0.12 * u.plate * u.plate * smoothstep(-1.0, 1.0, edge) * mix(0.6, 1.0, u.light);
        out = over(out, float3(0.02, 0.05, 0.12), shadow);
        float k = saturate(p.y / 168 + 0.5);
        float3 color = mix(mix(float3(0.137), float3(0.039), k), mix(float3(1), float3(0.945, 0.945, 0.955), k), u.light);
        color = mix(color, float3(0.5), 0.22 * smoothstep(1.2, 0.2, abs(edge + 0.5)));
        out = over(out, color, u.plate * smoothstep(aa, -aa, edge));
    }

    // The night: two edges closing on the bird's diagonal. Still a lens when the bird begins, never a bar across the planet
    // (a disc with a straight bar reads as "no entry").
    float arc = sqrt(max(R * R - across * across, 0.0));
    float first = mix(mix(-1.06, -0.30, u.one) * arc, -17.0, u.one * u.one * 0.6) - (1 - smoothstep(0.0, 0.06, u.one)) * 8;
    float second = mix(1.12, 0.46, u.two) * arc + (1 - smoothstep(0.0, 0.06, u.two)) * 8;
    float night = max(first - along, along - second), disc = r - R, shape = birdDistance(bird, p);
    float hold = smoothstep(0.0, 0.5, u.morph);
    float inside = mix(max(night, disc * hold - (1 - hold) * 40), shape, u.morph);
    float soft = mix(11.0, aa, pow(smoothstep(0.0, 1.0, u.morph), 0.55)), cover = 1 - smoothstep(-soft, soft, inside);
    float fall = saturate(along / (2 * R) + 0.5);
    float3 deep = mix(mix(float3(0.055, 0.155, 0.365), float3(0.022, 0.060, 0.175), fall), float3(0.040, 0.100, 0.235), u.morph);
    float3 pale = mix(mix(float3(0.13, 0.395, 0.86), float3(0.065, 0.27, 0.69), fall), float3(0.055, 0.165, 0.415), smoothstep(0.2, 1.0, u.morph));
    float3 ink = mix(float3(0.285, 0.292, 0.305), float3(0.138, 0.142, 0.152), saturate(p.y / 90 + 0.5));
    float3 body = mix(mix(deep, pale, u.light), ink, u.tone);

    // Beak and tail grow outward from the planet's edge, always solid. Outside the planet there is only ever the bird: the
    // night itself ends at the edge.
    float on = smoothstep(aa, -aa, disc), width = mix(aa * 1.6, aa, u.morph);
    float beyond = mix(max(night, disc), shape, u.morph) + max(disc, 0.0) * mix(3.2, 0.0, smoothstep(0.2, 0.92, u.morph));
    // None before the bird begins: along the bright edge it showed as a line of dark specks.
    float reach = (1 - smoothstep(-width, width, beyond)) * smoothstep(0.0, 0.08, u.morph);
    float3 color = body;
    if (on > 0) {
        float3 day = dayColor(saturate(along / (1.56 * R) + 0.5));
        day *= mix(float3(1), float3(0.80, 0.91, 1), pow(saturate(r / R), 7.0) * 0.55 * (1 - u.plate));
        float drop = (1 - smoothstep(-2.0, 5.0, birdDistance(bird, p - float2(0, 3)))) * u.plate;
        day = mix(day, day * float3(0.30, 0.60, 0.94), drop * 0.55);
        color = dusk(day, cover, body, u.light);
        // On the pale look laid over as light is, not added up: added, green ran out before blue and the edge turned cyan.
        float3 rim = float3(0.42, 0.72, 1) * smoothstep(u.s < 3 ? 2.2 : 1.1, 0.0, R - r) * facing * cover * (1 - u.morph) * 0.95;
        color = mix(color + rim, 1 - (1 - color) * (1 - rim), u.light);
    }
    float whole = on + reach * (1 - on);
    if (whole > 0) { out = over(out, mix(body, color, on / whole), whole); }
    out = over(out, float3(1), smoothstep(1.3, 0.1, abs(shape + 0.6)) * 0.17 * u.tone * out.a);
    return out * u.rise;
}
