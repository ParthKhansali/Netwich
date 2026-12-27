#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Four drifting radial color pools blended smoothly with subtle film grain.
// Drives the calm atmospheric backdrop behind the Overview header.
[[ stitchable ]] half4 ambient(float2 position, half4 color, float2 size, float time, half4 deep, half4 seamLeft, half4 seamRight, half4 accent) {
    float2 uv = position / max(size, float2(1.0));
    float aspect = size.y / max(size.x, 1.0);
    float2 p = float2(uv.x, uv.y * aspect);
    const float w = 6.2831853 / 50.0;
    float t = time;

    float2 a = float2(0.22 + 0.16 * sin(t * w + 0.4), (0.38 + 0.10 * cos(t * w * 2.0)) * aspect);
    float2 b = float2(0.80 + 0.14 * cos(t * w + 1.3), (0.42 + 0.12 * sin(t * w * 2.0 + 0.7)) * aspect);
    float2 c = float2(0.48 + 0.24 * cos(t * w * 3.0 + 2.1), (0.92 + 0.06 * sin(t * w + 1.9)) * aspect);
    float2 d = float2(0.62 + 0.22 * sin(t * w * 2.0 + 3.4), (0.70 + 0.12 * cos(t * w * 3.0 + 0.4)) * aspect);

    float2 da = p - a, db = p - b, dc = p - c, dd = p - d;
    float wa = exp(-dot(da, da) * 3.2);
    float wb = exp(-dot(db, db) * 3.2);
    float wc = exp(-dot(dc, dc) * 2.4);
    float wd = exp(-dot(dd, dd) * 4.0) * 0.8;
    float sum = wa + wb + wc + wd + 0.0001;
    float3 col = (float3(seamLeft.rgb) * wa + float3(seamRight.rgb) * wb + float3(deep.rgb) * wc + float3(accent.rgb) * wd) / sum;

    col *= 1.0 - 0.16 * smoothstep(0.6, 1.0, uv.y);
    float grain = fract(sin(dot(position, float2(12.9898, 78.233))) * 43758.5453);
    col += (grain - 0.5) / 255.0;
    return half4(half3(col), 1.0);
}
