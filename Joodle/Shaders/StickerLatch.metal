#include <metal_stdlib>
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

float block(float3 p, float3 extent, float radius) {
    float3 q = abs(p) - extent + radius;
    return length(max(q, 0.0)) + min(max(q.x, max(q.y, q.z)), 0.0) - radius;
}

float2 surface(float3 p, float3 axis) {
    float along = dot(p, axis);
    float radial = length(p - along * axis);
    float sine = axis.x * 0.56;
    float cosine = sqrt(1.0 - sine * sine);
    float2 face = float2(cosine * p.x - sine * p.z, sine * p.x + cosine * p.z);
    float rocker = block(float3(face.x, p.y, face.y), float3(16, 16, 11), 2.5);
    float socket = block(p + float3(0, 0, 1), float3(21, 20, 3), 2);
    float stem = max(radial - 5.6, abs(along - 17.0) - 16.0);
    float collar = bevel(float2(along - 28.0, radial), float2(3.2, 15.6), 2.35);
    float shaft = clamp(along - 34.0, 0.0, 29.9);
    float grip = length(float2(along - 34.0 - shaft, radial)) - (7.15 + 0.128 * shaft);
    float hardware = min(rocker, min(stem, collar));
    if (socket < min(hardware, grip)) return float2(socket, 2.0);
    return float2(min(hardware, grip), grip < hardware ? 1.0 : 0.0);
}

float3 normal(float3 p, float3 axis) {
    float3 h(0.08, 0, 0);
    return normalize(float3(
        surface(p + h.xyz, axis).x - surface(p - h.xyz, axis).x,
        surface(p + h.yxz, axis).x - surface(p - h.yxz, axis).x,
        surface(p + h.yzx, axis).x - surface(p - h.yzx, axis).x));
}
}

[[ stitchable ]]
half4 stickerPlate(float2 position, float width, float2 tilt, float progress) {
    using namespace latch;
    float2 p = position * (180.0 / width) - float2(90, 28.8);
    float rim = bevel(p, float2(89.7, 28.5), 10.5);
    if (rim > 0.45) return 0;
    float recess = bevel(p, float2(69.7, 21.8), 5);
    float3 light = keyLight(tilt);
    float noise = grain(floor(p * 2.25));
    float brush = grain(floor(p * float2(0.08, 3.0)));
    float2 edge = sign(p) * max(abs(p) - float2(79.2, 18.0), 0.0);
    float3 n = normalize(float3(edge * smoothstep(-3.1, 0.0, rim), 2.3));
    float3 view = normalize(float3(-p * float2(0.86, 1.9), 104));
    float3 metal = steel(n, view, light, float3(0.215, 0.207, 0.196), 9);
    float worn = smoothstep(-2.8, -1.7, rim + 1.3 * noise);
    metal += worn * float3(0.33, 0.27, 0.19) * (0.6 + noise);
    metal *= 1.0 - 0.74 * smoothstep(-1.8, -0.2, rim);
    float2 lattice = cos((p.x + float2(p.y, -p.y)) * 2.4);
    metal += 0.047 * lattice.x * lattice.y * (1.0 - smoothstep(-6.0, -4.5, rim));
    metal += 0.085 * brush + 0.092 * noise;
    metal *= 0.21 + 0.79 * smoothstep(0.0, 2.6, recess);
    metal += 0.24 * smoothstep(20.0, 22.0, p.y) * (1.0 - smoothstep(1.2, 2.6, recess));

    float2 bolt = abs(p) - float2(79.3, 18.1);
    if (length(bolt) < 5.7) {
        metal = screw(bolt * sign(p), light, p.x * p.y > 0 ? 0.61 : -0.84) + 0.066 * noise;
    }
    float lens = length(p - float2(79.6, 0));
    metal += progress * float3(0.42, 0.19, 0.01) * exp(-lens * 0.21);
    if (lens < 4.7) {
        metal = mix(float3(0.18, 0.12, 0.065) + progress * float3(1, 0.63, 0.056),
                    float3(0.058), smoothstep(2.4, 3.5, lens));
        metal += 0.46 * (1.0 - smoothstep(0.4, 1.5, length(p - float2(78.9, -1.2))));
    }
    return half4(half3(metal), 1) * half(1.0 - smoothstep(-0.35, 0.35, rim));
}

[[ stitchable ]]
half4 stickerHandle(float2 position, float width, float3 grip, float2 tilt) {
    using namespace latch;
    float2 screen = position * (180.0 / width) - float2(90, 28.8);
    float3 axis = normalize(grip.xyz);
    float3 ray = normalize(float3(screen, -243));
    float3 p = float3(screen, 0);
    p -= ray * (79.0 / -ray.z);
    for (int i = 0; i < 36; ++i) {
        float2 hit = surface(p, axis);
        if (hit.x < 0.075) {
            float3 n = normal(p, axis);
            float along = dot(p, axis);
            float3 radial = p - along * axis;
            float grainValue = grain(floor(float2(along, radial.y + 0.42 * radial.x) * 2.9));
            float isGrip = float(hit.y == 1.0);
            float3 tint = mix(float3(0.50, 0.445, 0.35), float3(0.156, 0.144, 0.137), isGrip);
            if (hit.y == 2.0) tint = float3(0.23, 0.21, 0.18);
            float3 color = steel(n, -ray, keyLight(tilt), tint, mix(15.0, 8.0, isGrip));
            float collarShade = 1.0 - 0.53 * (1.0 - smoothstep(3.1, 8.0, abs(along - 28.0)));
            color *= length(radial) < 10.5 ? collarShade : 1.0;
            color += grainValue * mix(0.098, 0.058, isGrip);
            color *= 0.42 + 0.58 * smoothstep(1.0, 7.0, p.z);
            return half4(half3(color), 1);
        }
        p += ray * hit.x;
        if (p.z < -13.0) break;
    }
    return 0;
}
