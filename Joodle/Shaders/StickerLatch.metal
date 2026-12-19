#include "StickerLight.h"
using namespace metal;

namespace latch {
float grain(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z) - 0.5;
}

float bevel(float2 p, float2 extent, float radius) {
    float2 q = abs(p) - extent + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

float3 keyLight(float2 tilt) {
    return normalize(float3(float2(-0.42, -0.76) + tilt * float2(1.3, 0.92), 0.88));
}

float3 steel(float3 n, float3 view, float3 light, float3 tint, float roughness) {
    float diffuse = saturate(dot(n, light));
    float3 r = reflect(-view, n);
    float highlight = saturate(dot(r, light));
    float strip = 1.0 - smoothstep(0.0, 0.28, abs(r.y - 0.32 * r.x - light.y));
    float edge = powr(1.0 - saturate(dot(n, view)), 3.0);
    return tint * (0.24 + 0.85 * diffuse) + float3(1, 0.94, 0.81) *
        (0.48 * powr(highlight, roughness) + 0.17 * strip * diffuse) +
        float3(0.62, 0.75, 0.93) * (0.26 * edge + 0.13 * smoothstep(0.65, 1.0, r.y));
}

float3 screw(float2 p, float3 light, float slant) {
    float r = length(p);
    float3 n = normalize(float3(p, sqrt(max(0.0, 22.0 - r * r))));
    float3 color = steel(n, float3(0, 0, 1), light, float3(0.44, 0.405, 0.35), 12);
    float slot = dot(p, normalize(float2(slant, 1)));
    color += 0.32 * (1.0 - smoothstep(0.0, 0.48, abs(slot - 0.74)));
    color *= 0.14 + 0.86 * smoothstep(0.35, 0.78, abs(slot));
    return mix(color, float3(0.046), smoothstep(4.05, 4.52, r));
}

float3 chrome(float3 normal, float2 tilt, float2 lamp, float spread) {
    float3 view(0, 0, 1);
    float3 light = keyLight(tilt);
    float3 reflected = reflect(-view, normal);
    float band = 1.0 - smoothstep(0.0, 0.25, abs(reflected.x - light.x));
    float3 metal = steel(normal, view, light, float3(0.64, 0.67, 0.71), 14) + 0.44 * band;
    if (lamp.x == 0) return metal;
    return metal + 0.92 * marquee::glints(reflected, tilt, spread, lamp);
}

half4 edge(float3 color, float distance) {
    return half4(half3(color), 1) * half(1.0 - smoothstep(-0.45, 0.45, distance));
}
}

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
    metal += groove * (0.18 + lamp.x * marquee::color(lamp.y, p.x < 0 ? 0 : 4.2) * 0.22);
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
        red += 0.22 * marquee::glints(reflected, tilt, 0.28, lamp);
        color = mix(color, red, 1.0 - smoothstep(-0.45, 0.45, d));
        boundary = min(boundary, d);
    }
    return edge(color, boundary);
}

[[ stitchable ]]
half4 stickerSpill(float2 position, float2 size, float2 lamp) {
    float2 uv = position / size;
    float3 distance(uv.x, uv.y, 1 - uv.x);
    float3 falloff = exp(-distance * distance * 17.0);
    falloff.xz *= 1.0 - 0.72 * smoothstep(0.22, 1.0, uv.y);
    float3 spill = marquee::color(lamp.y, 0) * falloff.x + marquee::color(lamp.y, 2.1) * falloff.y +
                   marquee::color(lamp.y, 4.2) * falloff.z;
    return half4(half3(spill), half(falloff.x + falloff.y + falloff.z)) * half(lamp.x * 0.22);
}
