#include "StickerLight.h"
using namespace metal;

constexpr sampler filmSampler(coord::normalized, address::clamp_to_edge, filter::linear);

static float relief(texture2d<half> film, float2 uv) {
    half4 pixel = film.sample(filmSampler, uv);
    return float(2 * pixel.r - pixel.a);
}

[[ stitchable ]]
half4 stickerPlastic(float2 position, texture2d<half> film, float2 size,
                     float padding, float rise, float2 tilt, float front, float2 lamp) {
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
    float height = abs(float(2 * base.r - base.a));
    float fold = smoothstep(0.12, 0.32, max(2 * length(slope), height));
    float2 normal = normalize(float3(slope, 0.42)).xy + (uv - 0.5) * 1.25;
    float2 reflection = normal - tilt * 2.4;
    float2 strips = cos(float2(dot(reflection, float2(4, 3)), dot(reflection, float2(-3, 4))));
    float highlight = smoothstep(0.28, 1.0, max(strips.x, strips.y * 0.82));
    half4 shaded = mix(base, half4(0.04, 0.06, 0.10, 0.24), half(0.42 * fold));
    half4 ambient = mix(shaded, half4(1), half(fold * highlight * 0.86));
    if (lamp.x <= 0) return ambient;

    float3 face = normalize(float3(slope * 1.8 + (uv - 0.5) * 0.42, 1));
    float3 ray = reflect(float3(0, 0, -1), face);
    float3 glint = marquee::glints(ray, tilt, 0.25, lamp);
    float intensity = max(glint.x, max(glint.y, glint.z));
    half4 sheen = half4(half3(glint), half(intensity)) * half(fold * 0.62);
    return sheen + ambient * (1 - sheen.a);
}
