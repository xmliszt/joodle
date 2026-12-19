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

    float2 step = max(1.0 / float2(film.get_width(), film.get_height()), 0.94 / float2(size.x, size.y - top));
    float2 dx(step.x, 0);
    float2 dy(0, step.y);
    float nw = relief(film, uv - dx - dy);
    float ne = relief(film, uv + dx - dy);
    float sw = relief(film, uv - dx + dy);
    float se = relief(film, uv + dx + dy);
    float west = relief(film, uv - dx);
    float east = relief(film, uv + dx);
    float north = relief(film, uv - dy);
    float south = relief(film, uv + dy);
    float2 slope = 0.25 * float2(nw + sw - ne - se + 2 * (west - east),
                                 nw + ne - sw - se + 2 * (north - south));
    float height = (4 * abs(float(2 * base.r - base.a)) + abs(west) + abs(east) + abs(north) + abs(south)) / 8;
    float fold = smoothstep(0.065, 0.35, max(1.65 * length(slope), height));
    float2 normal = normalize(float3(slope, 0.54)).xy + (uv - 0.5) * 1.25;
    float2 reflection = normal - tilt * 1.24;
    float2 strips = cos(float2(dot(reflection, float2(4, 3)), dot(reflection, float2(-3, 4))));
    float highlight = smoothstep(0.16, 1.0, max(strips.x, strips.y * 0.82));
    half4 shaded = mix(base, half4(0.04, 0.06, 0.10, 0.24), half(0.42 * fold));
    half4 ambient = mix(shaded, half4(1), half(fold * highlight * 0.86));
    if (lamp.x <= 0) return ambient;

    float3 face = normalize(float3(slope * 1.38 + (uv - 0.5) * 0.42, 1));
    float3 ray = reflect(float3(0, 0, -1), face);
    float4 sheen = marquee::glints(ray, tilt, 0.46, lamp) * (fold * 0.53);
    return half4(sheen + float4(ambient) * (1 - sheen.a));
}
