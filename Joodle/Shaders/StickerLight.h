#pragma once
#include <metal_stdlib>
using namespace metal;

namespace marquee {
static inline float3 color(float phase, float offset) {
    float3 hue = 0.5 + 0.5 * cos(phase + offset + float3(0, -2.0944, 2.0944));
    return 0.06 + 0.94 * hue * hue;
}

static inline float3 glints(float3 reflected, float2 tilt, float spread, float2 lamp) {
    float2 ray = reflected.xy - tilt * float2(0.74, 0.63);
    float2 sides = 1 - smoothstep(0.0, spread, abs(ray.x - float2(-0.76, 0.76)));
    float top = 1 - smoothstep(0.0, spread, abs(ray.y + 0.72));
    return lamp.x * (color(lamp.y, 0) * sides.x + color(lamp.y, 2.1) * top +
                     color(lamp.y, 4.2) * sides.y);
}
}
