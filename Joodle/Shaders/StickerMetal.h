#pragma once
#include "StickerLight.h"

namespace latch {
static inline float grain(float2 p) {
    float3 q = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yzx + 33.33);
    return fract((q.x + q.y) * q.z) - 0.5;
}

static inline float bevel(float2 p, float2 extent, float radius) {
    float2 q = abs(p) - extent + radius;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

static inline float3 keyLight(float2 tilt) {
    return normalize(float3(float2(-0.42, -0.76) + tilt * float2(1.3, 0.92), 0.88));
}

static inline float3 steel(float3 n, float3 view, float3 light, float3 tint, float roughness) {
    float diffuse = saturate(dot(n, light));
    float3 r = reflect(-view, n);
    float highlight = saturate(dot(r, light));
    float strip = 1.0 - smoothstep(0.0, 0.28, abs(r.y - 0.32 * r.x - light.y));
    float edge = powr(1.0 - saturate(dot(n, view)), 3.0);
    return tint * (0.24 + 0.85 * diffuse) + float3(1, 0.94, 0.81) *
        (0.48 * powr(highlight, roughness) + 0.17 * strip * diffuse) +
        float3(0.62, 0.75, 0.93) * (0.26 * edge + 0.13 * smoothstep(0.65, 1.0, r.y));
}

static inline float3 screw(float2 p, float3 light, float slant) {
    float r = length(p);
    float3 n = normalize(float3(p, sqrt(max(0.0, 22.0 - r * r))));
    float3 color = steel(n, float3(0, 0, 1), light, float3(0.44, 0.405, 0.35), 12);
    float slot = dot(p, normalize(float2(slant, 1)));
    color += 0.32 * (1.0 - smoothstep(0.0, 0.48, abs(slot - 0.74)));
    color *= 0.14 + 0.86 * smoothstep(0.35, 0.78, abs(slot));
    return mix(color, float3(0.046), smoothstep(4.05, 4.52, r));
}

static inline float3 chrome(float3 normal, float2 tilt, float2 lamp, float spread) {
    float3 view(0, 0, 1);
    float3 light = keyLight(tilt);
    float3 reflected = reflect(-view, normal);
    float band = 1.0 - smoothstep(0.0, 0.25, abs(reflected.x - light.x));
    float3 metal = steel(normal, view, light, float3(0.64, 0.67, 0.71), 14) + 0.44 * band;
    if (lamp.x == 0) return metal;
    float4 lightField = marquee::glints(reflected, tilt, spread * 0.86, lamp);
    return metal * (1 - 0.6 * lightField.a) + 2.25 * lightField.rgb;
}

static inline half4 edge(float3 color, float distance) {
    return half4(half3(color), 1) * half(1.0 - smoothstep(-0.45, 0.45, distance));
}
}
