#include "StickerMetal.h"
using namespace metal;

[[ stitchable ]]
half4 stickerPlate(float2 position, float2 size, float2 tilt, float2 lamp) {
    using namespace latch;
    float2 p = (position - size * 0.5) * (60.0 / size.x);
    float h = 30 * size.y / size.x - 4;
    float rim = bevel(p, float2(15, h), 8);
    if (rim > 0.5) return 0;
    float3 light = keyLight(tilt);
    float2 outside = sign(p) * max(abs(p) - float2(7, h - 8), 0.0);
    float3 n = normalize(float3(outside * smoothstep(-3.2, 0.0, rim), 3.2));
    float3 metal = chrome(n, tilt, lamp, 0.53) * 0.72;
    metal += 0.08 * grain(floor(p * float2(3, 0.12))) + 0.05 * grain(floor(p * 2));
    float slot = bevel(p, float2(7.5, h - 17), 7);
    metal *= 0.13 + 0.87 * smoothstep(0.0, 1.6, slot);
    float groove = 1 - smoothstep(0.0, 1.0, abs(slot + 1.2));
    float3 lip = normalize(float3(sign(p.x) * 0.48, p.y / h * 0.32, 1));
    metal += groove * (0.18 + 1.15 * marquee::glints(reflect(float3(0, 0, -1), lip), tilt, 0.51, lamp).rgb);
    float2 bolt = float2(p.x, abs(p.y) - h + 10);
    if (length(bolt) < 4.6) metal = screw(bolt, light, sign(p.y) * 0.68);
    return edge(metal, rim);
}

[[ stitchable ]]
half4 stickerHandle(float2 position, float2 size, float grip, float depth, float2 tilt, float2 lamp) {
    using namespace latch;
    float scale = 60 / size.x;
    float2 p = (position - size * 0.5) * scale;
    float3 light = keyLight(tilt);
    float y = grip * scale;
    float2 ball = p - float2(0, y);
    float radius = 18.6 + depth * 5.8;
    float d = length(ball) - radius;
    float plate = bevel(p, float2(21, 24), 6);
    float rod = abs(p.x) - 5.6;
    bool onShaft = abs(p.y - y * 0.5) <= abs(y * 0.5);
    if (d > 0.5 && plate > 0.5 && (!onShaft || rod > 0.5)) return 0;

    float3 color = float3(0);
    float boundary = plate;
    if (plate <= 0.5) {
        float2 normal = sign(p) * max(abs(p) - float2(15, 18), 0.0);
        color = chrome(normalize(float3(normal * smoothstep(-3.5, 0.0, plate), 2)), tilt, lamp, 0.61);
        color *= 0.66 + 0.055 * grain(floor(p * float2(0.4, 3)));
        float socket = length(p);
        color *= 0.14 + 0.86 * smoothstep(14.5, 16.5, socket);
        if (socket < 13) {
            float3 joint = normalize(float3(p, sqrt(max(0.0, 169 - socket * socket))));
            color = chrome(joint, tilt, lamp, 0.46) * 0.72;
        }
        float2 bolt = abs(p) - float2(15, 18);
        if (length(bolt) < 3.5) color = screw(bolt * sign(p) * 1.32, light, 0.68);
    }
    if (onShaft && rod < 0.5) {
        float nx = clamp(p.x / 5.6, -1.0, 1.0);
        float3 stem = chrome(float3(nx, 0, sqrt(1 - nx * nx)), tilt, lamp, 0.21);
        stem *= 0.6 + 0.4 * smoothstep(1.0, 9.0, d);
        color = mix(color, stem, 1.0 - smoothstep(-0.6, 0.5, rod));
        boundary = min(boundary, rod);
    }
    if (d < 0.5) {
        float2 xy = ball / radius;
        float3 normal = normalize(float3(xy, sqrt(max(0.0, 1 - dot(xy, xy)))));
        float3 reflected = reflect(float3(0, 0, -1), normal);
        float shine = saturate(dot(light, reflected));
        float diffuse = saturate(dot(normal, light));
        float3 red = float3(0.34, 0.012, 0.024) + float3(0.72, 0.074, 0.038) * diffuse;
        red += float3(0.94, 0.92, 0.9) * (0.88 * powr(shine, 52.0) + 0.18 * powr(shine, 6.0));
        red += float3(0.54, 0.18, 0.09) * powr(1 - normal.z, 2.0);
        red += 0.22 * marquee::glints(reflected, tilt, 0.28, lamp).rgb;
        color = mix(color, red, 1.0 - smoothstep(-0.45, 0.45, d));
        boundary = min(boundary, d);
    }
    return edge(color, boundary);
}

[[ stitchable ]]
half4 stickerSpill(float2 position, float2 size, float2 lamp) {
    float2 ray = (position / size - 0.5) * 1.5;
    float4 glow = marquee::field(ray, 0.39, lamp) * 0.76;
    float4 backdrop = float4(0.045, 0.065, 0.14, 1) * (0.82 * lamp.x);
    return half4(glow + backdrop * (1 - glow.a));
}
