#include <SwiftUI/SwiftUI_Metal.h>
#include <metal_stdlib>
using namespace metal;

/// Turn a ball that carries one icon on its front and one on its back. The icons
/// lie side by side in the layer. `turn` is in radians around the horizontal axis
/// and `shading` is how dark the ball's edge gets. At rest the front icon is
/// drawn flat and unchanged, with no shading.
[[ stitchable ]]
half4 moodOrb(float2 position, SwiftUI::Layer layer, float side, float turn, float shading) {
    float radius = side * 0.5;
    float2 p = (position - radius) / radius;
    float reach = length(p);
    float c = cos(turn);
    float s = sin(turn);
    float turning = s * s;
    bool back = c < 0;

    float2 ball = p / max(reach, 0.999) * 0.999;
    ball = reach > 0.999 ? ball : p;
    float3 normal(ball, sqrt(1 - dot(ball, ball)));
    float3 surface(normal.x, normal.y * c - normal.z * s, normal.y * s + normal.z * c);
    float3 facing = back ? float3(surface.x, -surface.y, -surface.z) : surface;

    // Each icon is gone before the ball is edge-on, so the two never show together.
    half4 ink = 0;
    if (facing.z > 0) {
        float across = length(facing.xy);
        float2 round = across < 0.001 ? float2(0) : facing.xy / across * asin(min(across, 1.0)) * radius;
        float2 point = mix(p * radius, round, smoothstep(0.0, 0.2, turning));
        if (all(abs(point) < radius - 0.5)) {
            ink = layer.sample(point + radius + float2(back ? side : 0, 0));
            ink *= half(smoothstep(0.25, 0.85, abs(c)));
        }
    }

    float rim = pow(1 - normal.z, 2.0);
    float seam = exp(-pow(surface.z * 13, 2)) * (1 - rim) * 0.25;
    float shade = (rim + seam) * turning * shading * saturate((1 - reach) * radius + 0.5);
    return ink + half4(0, 0, 0, half(shade)) * (1 - ink.a);
}
