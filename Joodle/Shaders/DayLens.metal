#include <SwiftUI/SwiftUI_Metal.h>
#include <metal_stdlib>
using namespace metal;

/// Bend a picture as through a thick glass square with round corners. The
/// middle is unchanged. In a band along the edge, each point shows what lies
/// further out, up to `bend` points at the rim, and red and blue bend a little
/// less and more than green by the share `fringe`. Outside the square nothing
/// is drawn.
[[ stitchable ]]
half4 dayLens(float2 position, SwiftUI::Layer layer, float2 center, float side, float radius,
              float band, float bend, float fringe) {
    float2 p = position - center;
    float2 q = abs(p) - (side * 0.5 - radius);
    float2 outer = max(q, 0.0);
    float edge = length(outer) + min(max(q.x, q.y), 0.0) - radius;
    if (edge > 0) return 0;

    float depth = saturate(1 + edge / band);
    if (depth <= 0 || bend <= 0) return layer.sample(position) * half(saturate(-edge));

    // From the middle, so that the bend turns smoothly around the corners.
    float2 away = normalize(p);
    half4 color = 0;
    // The band squeezes several points into one, so a single sample would break thin lines.
    for (int i = 0; i < 5; i++) {
        float offset = (i - 2) / 15.0;
        float d = saturate(depth + offset / band);
        float2 point = position + away * offset;
        float2 shift = away * d * d * bend;
        half4 green = layer.sample(point + shift);
        color += half4(layer.sample(point + shift * (1 - fringe)).r, green.g,
                       layer.sample(point + shift * (1 + fringe)).b, green.a);
    }
    return color / 5 * half(saturate(-edge));
}
