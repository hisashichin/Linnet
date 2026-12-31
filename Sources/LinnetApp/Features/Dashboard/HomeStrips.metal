#include <metal_stdlib>
using namespace metal;

// The strips of the home page's cover. A frame is the sum of several moments within the time a shutter would stand open, so that narrow
// strips on their way run into one another instead of jumping by more than their own width. `HomeStripsDrawing` says where they stand.
struct StripEdge { float x, end, photo, light; };
struct StripMoment { float2 size; float part, shift, dim, count; };
struct StripPhoto { float x, width, left, top, height, show, clear, light, part; };
struct StripPoint { float4 at [[position]]; float y; float column; float photo; float light; };

vertex StripPoint stripVertex(uint corner [[vertex_id]], uint i [[instance_id]], constant StripEdge *edges [[buffer(0)]], constant StripMoment &m [[buffer(1)]]) {
    StripEdge e = edges[i];
    float x = (corner & 1 ? e.end : e.x) + m.shift, y = corner >> 1;
    StripPoint p;
    p.at = float4(x / m.size.x * 2 - 1, 1 - y * 2, 0, 1);
    p.y = y; p.column = (float(i) + 0.5) / m.count; p.photo = e.photo; p.light = e.light;
    return p;
}
/// The photo's colours from top to foot, for as much as the photo itself does not show.
fragment float4 stripBands(StripPoint p [[stage_in]], constant StripMoment &m [[buffer(1)]], texture2d<float> bands [[texture(0)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float a = m.part * (1 - p.photo);
    float3 c = bands.sample(smooth, float2(p.column, p.y)).rgb * m.dim;
    return float4((c + (1 - c) * p.light) * a, a);
}
/// The page between two strips.
fragment float4 stripGap(StripPoint p [[stage_in]], constant float4 &page [[buffer(1)]]) { return page; }
/// Read by the pixel, not by the moment's little shift, so that at rest it is as sharp as it is.
fragment float4 stripPhoto(StripPoint p [[stage_in]], constant StripPhoto &f [[buffer(1)]], texture2d<float> photo [[texture(0)]], texture2d<float> blurred [[texture(1)]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 at = float2((p.at.x - f.x - f.left) / f.width, (p.at.y + f.top) / f.height);
    float a = f.part * f.show;
    // Out of focus while it is closed; `clear` as it is pointed at or opens.
    float3 c = mix(blurred.sample(smooth, at).rgb, photo.sample(smooth, at).rgb, f.clear);
    return float4((c + (1 - c) * f.light) * a, a);
}

vertex float4 stripWhole(uint id [[vertex_id]]) { return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1); }
/// The sum on the page, darker towards the foot for the words that stand there.
fragment float4 stripSum(float4 at [[position]], constant float2 &shade [[buffer(0)]], texture2d<float> sum [[texture(0)]]) {
    float4 c = sum.read(uint2(at.xy));
    float u = clamp((at.y - (float(sum.get_height()) - shade.x)) / shade.x, 0.0, 1.0), k = shade.y * u * u * (3 - 2 * u);
    return float4(c.rgb * (1 - k) + float3(0.07, 0.086, 0.118) * k * c.a, c.a);
}
