#include "StickerLight.h"
using namespace metal;

constexpr sampler filmSampler(coord::normalized, address::clamp_to_edge, filter::linear);

static float relief(texture2d<half> film, float2 uv) {
    half4 pixel = film.sample(filmSampler, uv);
    return float(2 * pixel.r - pixel.a);
}

static half4 ambientFilm(half4 base, float2 reflection, float fold, float threshold) {
    float2 strips = cos(float2(dot(reflection, float2(4, 3)), dot(reflection, float2(-3, 4))));
    float highlight = smoothstep(threshold, 1.0, max(strips.x, strips.y * 0.82));
    half4 shaded = mix(base, half4(0.04, 0.06, 0.10, 0.24), half(0.42 * fold));
    return mix(shaded, half4(1), half(fold * highlight * 0.86));
}

static half4 neutralFilm(texture2d<half> film, float2 uv, half4 base, float2 tilt) {
    float2 dx(1.5 / film.get_width(), 0);
    float2 dy(0, 1.5 / film.get_height());
    float2 slope(relief(film, uv - dx) - relief(film, uv + dx),
                 relief(film, uv - dy) - relief(film, uv + dy));
    float height = abs(float(2 * base.r - base.a));
    float fold = smoothstep(0.12, 0.32, max(2 * length(slope), height));
    float2 normal = normalize(float3(slope, 0.42)).xy + (uv - 0.5) * 1.25;
    float2 reflection = normal - tilt * 2.4;
    return ambientFilm(base, reflection, fold, 0.28);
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
    constexpr float ignitionBlend = 0.5;
    half4 neutral = 0;
    if (lamp.x < ignitionBlend) {
        neutral = neutralFilm(film, uv, base, tilt);
        if (lamp.x <= 0) return neutral;
    }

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
    half4 ambient = ambientFilm(base, reflection, fold, 0.16);
    if (lamp.x < ignitionBlend) ambient = mix(neutral, ambient, half(smoothstep(0.0, ignitionBlend, lamp.x)));

    float3 face = normalize(float3(slope * 1.38 + (uv - 0.5) * 0.42, 1));
    float3 ray = reflect(float3(0, 0, -1), face);
    float4 sheen = marquee::glints(ray, tilt, 0.46, lamp) * (fold * 0.53);
    return half4(sheen + float4(ambient) * (1 - sheen.a));
}
