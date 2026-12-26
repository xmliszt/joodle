#include <SwiftUI/SwiftUI_Metal.h>
#include <metal_stdlib>
using namespace metal;

/// Return where a point of the ball's surface falls on the flat icon that faces it.
/// `swell` enlarges the icon, so both icons still show when the ball is edge-on.
static float2 iconPoint(float3 surface, float radius, float swell) {
    float across = length(surface.xy);
    float angle = atan2(across, surface.z);
    return across < 0.001 ? float2(0) : surface.xy / across * angle * radius * 0.94 / swell;
}

/// Return the color of one of the two icons, which lie side by side in the layer.
static half4 icon(SwiftUI::Layer layer, float2 point, float side, bool back) {
    if (any(abs(point) > side * 0.5 - 0.5)) { return half4(0); }
    return layer.sample(point + side * 0.5 + float2(back ? side : 0, 0));
}

/// A glass ball with an icon on its front and one on its back. `turn` is in
/// radians around the horizontal axis; the light and the glass stay still.
/// `clear` is 1 when the icon on the far side shows through the ball.
[[ stitchable ]]
half4 moodOrb(float2 position, SwiftUI::Layer layer, float side, float turn, float dark, float contrast, float clear) {
    float radius = side * 0.5;
    float2 p = (position - radius) / radius;
    float reach = length(p);
    float cover = saturate((1 - reach) * radius + 0.5);
    if (cover <= 0) { return half4(0); }
    p = reach > 0.999 ? p / reach * 0.999 : p;
    float3 normal(p, sqrt(1 - dot(p, p)));

    float c = cos(turn);
    float s = sin(turn);
    float3 surface(normal.x, normal.y * c - normal.z * s, normal.y * s + normal.z * c);
    float3 far(normal.x, normal.y * c + normal.z * s, normal.y * s - normal.z * c);
    float turning = s * s;
    float swell = 1 + 0.55 * turning;

    bool back = surface.z < 0;
    float3 facing = back ? float3(surface.x, -surface.y, -surface.z) : surface;
    half4 ink = icon(layer, iconPoint(facing, radius, swell), side, back);
    bool farBack = far.z < 0;
    float3 farFacing = farBack ? float3(far.x, -far.y, -far.z) : far;
    half4 through = icon(layer, iconPoint(farFacing, radius, swell) * 0.8, side, farBack);

    // Body: dark toward the rim, with light gathered low where it leaves the ball.
    float rim = pow(1 - normal.z, 2.4);
    float below = saturate(dot(normal, normalize(float3(0.28, 0.86, 0.42))));
    float above = saturate(dot(normal, normalize(float3(-0.30, -0.80, 0.52))));
    float shade = rim * mix(0.26, 0.50, dark) * mix(1.0, 1.5, contrast);
    half4 color = half4(0, 0, 0, half(shade));
    float caustic = pow(below, 5) * rim * mix(1.5, 1.1, dark);
    color = mix(color, half4(1), half(saturate(caustic)));

    // The seam between the halves, only seen while the ball turns.
    float seam = exp(-pow(surface.z * 13, 2)) * turning * (1 - rim);
    color = mix(color, half4(half3(half(dark)), 1), half(seam * 0.07));

    color = color * (1 - through.a * half(0.20 * turning * clear)) + through * half(0.20 * turning * clear);
    float edge = mix(1.0, 0.45, rim);
    color = color * (1 - ink.a * half(edge)) + ink * half(edge);

    // Light: a soft window high on the ball and a small hot spot.
    float window = smoothstep(0.80, 0.97, above) * smoothstep(0.02, 0.34, normal.z);
    float spot = pow(saturate(dot(normal, normalize(float3(-0.42, -0.62, 0.66)))), 90);
    float light = (window * mix(0.34, 0.13, dark) + spot * mix(0.85, 0.60, dark)) * mix(1.0, 0.35, contrast);
    color = mix(color, half4(1), half(saturate(light)));
    return color * half(cover);
}
