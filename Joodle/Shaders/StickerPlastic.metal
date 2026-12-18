#include <metal_stdlib>
using namespace metal;

constexpr sampler filmSampler(coord::normalized, address::clamp_to_edge, filter::linear);

static float relief(texture2d<half> film, float2 uv) {
    half4 pixel = film.sample(filmSampler, uv);
    return float(2 * pixel.r - pixel.a);
}

[[ stitchable ]]
half4 stickerPlastic(float2 position, texture2d<half> film, float2 size,
                     float padding, float rise, float2 tilt, float front) {
    float x = position.x / size.x;
    float top = rise * 4 * x * (1 - x);
    float2 uv(x, (position.y - padding - top) / (size.y - top));
    if (uv.y < 0 || uv.y > 1) return 0;

    half4 base = film.sample(filmSampler, uv);
    if (!front) return base;

    float2 dx(1.5 / film.get_width(), 0);
    float2 dy(0, 1.5 / film.get_height());
    float2 slope(relief(film, uv - dx) - relief(film, uv + dx),
                 relief(film, uv - dy) - relief(film, uv + dy));
    float edge = smoothstep(0.018, 0.16, length(slope));
    float3 normal = normalize(float3(slope, 0.26));
    float3 halfway = normalize(float3(float2(-0.34, -0.42) + tilt * 1.55, 1));
    half glint = half(0.92 * edge * powr(saturate(dot(normal, halfway)), 24.0));
    return mix(base, half4(1), glint);
}
