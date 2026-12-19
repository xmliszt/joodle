#pragma once
#include <metal_stdlib>
using namespace metal;

namespace marquee {
struct Bulb {
    float2 direction;
    float3 color;
};

constant Bulb bulbs[] = {
    {{-0.80,  0.56}, {1.00, 0.28, 0.05}},
    {{-0.80,  0.04}, {1.00, 0.06, 0.27}},
    {{-0.80, -0.48}, {0.65, 0.16, 1.00}},
    {{-0.51, -0.80}, {0.12, 0.53, 1.00}},
    {{ 0.00, -0.80}, {0.08, 0.95, 0.73}},
    {{ 0.51, -0.80}, {1.00, 0.73, 0.10}},
    {{ 0.80, -0.48}, {1.00, 0.22, 0.07}},
    {{ 0.80,  0.04}, {1.00, 0.08, 0.53}},
    {{ 0.80,  0.56}, {0.22, 0.50, 1.00}}
};

static inline float4 field(float2 ray, float spread, float2 lamp) {
    if (lamp.x <= 0) return 0;
    constexpr int count = sizeof(bulbs) / sizeof(Bulb);
    float4 light = 0;
    for (int i = 0; i < count; i++) {
        float gap = abs(lamp.y * count - float(i));
        float offset = min(gap, count - gap);
        float brightness = 0.16 + 0.84 * exp2(-1.45 * offset * offset);
        float2 delta = (ray - bulbs[i].direction) / spread;
        light += float4(bulbs[i].color, 1) * brightness * exp2(-2.5 * dot(delta, delta));
    }
    return light * (lamp.x / (1.0 + 0.26 * light.a));
}

static inline float4 glints(float3 reflected, float2 tilt, float spread, float2 lamp) {
    return field(reflected.xy - tilt * float2(0.74, 0.63), spread, lamp);
}
}
