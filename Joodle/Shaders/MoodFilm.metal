#include <SwiftUI/SwiftUI_Metal.h>
#include "StickerMetal.h"
using namespace metal;

// Lengths are in film units: 6 per millimetre of 35 mm film.
namespace film {
constant float halfHeight = 105;
constant float2 perforation = float2(5.94, 8.38);
constant float perforationRadius = 3.06;
constant float perforationPitch = 28.5;
constant float perforationRow = 84.6;
constant float framePitch = 171;
constant float2 window = float2(79.5, 72);
constant float2 lampPanel = float2(116, 131);

constexpr sampler printSampler(coord::pixel, address::clamp_to_zero, filter::linear);
constexpr sampler wearSampler(coord::normalized, address::repeat, filter::linear);

/// The strip where it lies flat, and the cylinder it bends over at each end.
struct Surface {
    float along;
    float across;
    float lean;
    float facing;
    float overshoot;
};

static inline Surface surface(float2 p, float flatReach, float bend) {
    float past = max(0.0, abs(p.x) - flatReach);
    float turn = past / bend;
    float lean = asin(min(turn, 1.0));
    float facing = sqrt(max(0.0, 1.0 - min(turn, 1.0) * min(turn, 1.0)));
    Surface s;
    s.along = sign(p.x) * (min(abs(p.x), flatReach) + bend * lean);
    s.across = p.y * (1.0 + bend * (1.0 - facing) / 820.0);
    s.lean = sign(p.x) * lean;
    s.facing = facing;
    s.overshoot = past - bend;
    return s;
}

static inline float2 perforationOffset(float2 q) {
    float x = q.x - perforationPitch * (floor(q.x / perforationPitch) + 0.5);
    return float2(x, abs(q.y) - perforationRow);
}

/// Shift each mark by the extra space up to its center, keeping its original size.
static inline float spacingOffset(float x, float pitch, float pitchScale) {
    float index = floor(x / (pitch * pitchScale));
    return (index + 0.5) * pitch * (pitchScale - 1);
}

/// Slow, seamless unevenness, from -1 to 1.
static inline float drift(float2 p) {
    float a = sin(p.x + 1.9 * sin(0.63 * p.y + 1.1));
    float b = sin(0.71 * p.y - 1.4 * sin(0.47 * p.x + 2.3));
    return 0.5 * (a * b + 0.6 * sin(1.83 * p.x - 1.27 * p.y + a) + 0.4 * b);
}

/// Edge print at `q` on the film, from an atlas of two frames to a row.
static inline float edgePrint(float2 q, texture2d<half> atlas) {
    float slot = q.x / framePitch + 1.5;
    float depth = halfHeight - abs(q.y);
    if (slot < 0 || slot >= 8 || depth > 13) return 0;
    float2 cell = float2(fmod(floor(slot), 2) * 513, floor(slot / 2) * 108);
    float down = q.y < 0 ? 6 + 3 * depth : 60 + 3 * (13 - depth);
    return atlas.sample(printSampler, cell + float2(fract(slot) * 513, down)).r;
}

/// Scratches and dust at `q` on the film.
static inline float2 wear(float2 q, texture2d<half> atlas) {
    return float2(atlas.sample(wearSampler, float2(q.x / 498.75, q.y / (2 * halfHeight) + 0.5)).gb);
}

/// Light arriving through the lamp panel under the gate, from 0 to 1.
static inline float backlight(float2 p) {
    float edge = latch::bevel(p, lampPanel, 18);
    float panel = 1.0 - smoothstep(-20.0, 11.0, edge);
    float spill = 0.40 * exp(-max(edge, 0.0) / 34);
    float2 hot = (p - float2(-22, -30)) / float2(165, 175);
    return max(panel * (1.0 - 0.5 * dot(hot, hot)), spill) + 0.03 * drift(p / 29);
}

/// A tall softbox above the strip and a weaker cool one on the far side.
static inline float2 reflections(float3 normal, float2 p, float2 tilt) {
    float3 view = normalize(float3(-p / 520, 1));
    float3 r = reflect(-view, normal);
    float3 key = latch::keyLight(tilt);
    float slant = r.x - key.x * 1.05 + 0.16 * (r.y - 0.1);
    float core = exp(-pow(slant / 0.075, 2.0));
    float halo = exp(-pow(slant / 0.30, 2.0));
    float fill = exp(-pow((r.x - 0.80 - 0.5 * tilt.x) / 0.17, 2.0));
    return float2(0.62 * core + 0.38 * halo, fill);
}
}

/// The film strip over the doodle in `content`. Alpha in `content` is ink:
/// the day's doodle fixed under the gate, or with `faces` set, one face per
/// frame travelling with the strip. A faint veil over `content` keeps the
/// whole stage in the effect; it is not ink. `photoPitchScale` is zero in the mood
/// picker and the frame pitch multiplier on a photo strip.
template <bool spreadFrames>
static inline half4 renderFilm(float2 position, SwiftUI::Layer content, float2 size, float scale, float travel,
               float2 bend, float2 tilt, float dark, float faces, float solid, float engaged, float photoPitchScale,
               texture2d<half> atlas, device const half4 *inks, int inkCount) {
    using namespace film;
    float2 p = (position - size * 0.5) / scale;
    float pixel = (photoPitchScale > 0 ? 0.7 : 0.36) / scale;
    Surface s = surface(p, bend.x, bend.y);
    float2 q = float2(s.along + travel, s.across);

    float outer = max(abs(q.y) - halfHeight, photoPitchScale > 0 ? abs(p.x) - bend.x : s.overshoot);
    float2 holesAt = q;
    float2 printAt = q;
    if (spreadFrames) {
        float x = p.x + bend.x;
        holesAt.x -= spacingOffset(x, perforationPitch, photoPitchScale);
        printAt.x -= spacingOffset(x, framePitch, photoPitchScale);
    }
    float2 hole = perforationOffset(holesAt);
    float2 seen = float2(hole.x * max(s.facing, 0.12), hole.y);
    float cut = latch::bevel(seen, perforation * float2(max(s.facing, 0.12), 1), perforationRadius * max(s.facing, 0.3));
    float body = max(outer, -cut);
    float cover = 1.0 - smoothstep(-pixel, pixel, body);

    float2 below = float2(p.x, s.across) - float2(0.9, 1.9);
    float2 spread = float2(p.x, s.across) - float2(2.5, 7.0);
    float2 shadowHole = perforationOffset(float2(holesAt.x - 0.9, q.y - 1.9));
    float shadowCut = latch::bevel(shadowHole, perforation, perforationRadius);
    float reach = bend.x + bend.y;
    float contact = 1.0 - smoothstep(-1.2, 2.2, max(max(abs(below.y) - halfHeight, abs(below.x) - reach), -shadowCut));
    float ambient = 1.0 - smoothstep(-12.0, 15.0, max(abs(spread.y) - halfHeight, abs(spread.x) - reach + 6));
    float onTable = 1.0 - smoothstep(-0.4, 0.4, abs(p.x) - reach + 3.0 / scale);
    float shade = onTable * max(contact * mix(0.42, 0.62, dark), ambient * mix(0.26, 0.5, dark) * step(0.0, outer));

    float2 inkPosition = faces > 0 ? float2(size.x * 0.5 + s.along * scale, size.y * 0.5 + q.y * scale) : position;
    float ink = saturate((float(content.sample(inkPosition).a) - 0.012) / 0.988);

    if (cover <= 0) {
        if (photoPitchScale > 0) return 0;
        float4 under = float4(0, 0, 0, shade);
        if (outer < 0) {
            float2 pin = float2(abs(p.x) - 71.25, abs(p.y) - perforationRow);
            float tooth = latch::bevel(pin, float2(4.9, 6.9) * (0.7 + 0.3 * engaged), 2.6);
            float seat = engaged * (1.0 - smoothstep(-pixel, pixel, tooth));
            if (seat > 0) {
                float2 dome = pin * float2(sign(p.x), sign(p.y)) / float2(4.9, 6.9);
                float3 n = normalize(float3(dome * smoothstep(0.55, 1.25, length(dome)) * 1.1 + dome * 0.12, 1));
                float3 steel = latch::chrome(n, tilt, 0, 0.5) * mix(1.0, 0.74, dark);
                under = mix(under, float4(steel, 1), seat);
            }
        }
        half4 bare = half4(inks[0]) * half(ink * (1 - faces) * (1 - under.a));
        return half4(half3(under.rgb * under.a), half(under.a)) + bare;
    }

    int frame = int(floor(q.x / framePitch + 0.5));
    bool exposed = photoPitchScale == 0 && frame >= 0 && frame < inkCount;
    float2 inFrame = float2(q.x - float(frame) * framePitch, q.y);
    float window = latch::bevel(inFrame, film::window, 1.8);
    float opening = exposed ? 1.0 - smoothstep(-pixel - 0.12, pixel + 0.12, window) : 0.0;

    float2 marks = film::wear(q, atlas);
    float light = backlight(p) * (0.35 + 0.65 * s.facing);
    float mottle = 0.7 * drift(q / 17) + 0.3 * drift(q / 6.3 + 5);
    float emulsion = latch::grain(floor(p * scale * 3));

    float3 acetate = mix(float3(0.070, 0.066, 0.076), float3(0.032, 0.033, 0.040), dark);
    acetate += float3(0.205, 0.172, 0.155) * light * (1 + 0.22 * mottle) * mix(1.0, 0.34, dark);
    float3 amber = float3(1.0, 0.79, 0.43) * mix(0.62 + 0.38 * light, 0.70, dark);
    acetate = mix(acetate, amber, film::edgePrint(printAt, atlas));

    float3 color = acetate;
    float alpha = mix(0.95, 1.0, solid);
    if (opening > 0) {
        float3 dye = float3(inks[frame].rgb);
        float rim = 0.6 * exp(window / 4.5) + 0.4 * exp(window / 26.0);
        float density = rim + 0.06 * mottle + 0.016 * emulsion;
        float exposure = light - 0.34 * density;
        float3 gel;
        if (frame == 0) {
            gel = mix(mix(float3(0.62, 0.68, 0.74), float3(0.965, 0.972, 0.975), light),
                      mix(float3(0.13, 0.155, 0.185), float3(0.25, 0.28, 0.315), light), dark);
            gel *= 1 - 0.14 * density;
        } else {
            float3 pigment = max(dye, 0.075);
            float thickness = mix(1.02, 0.038, smoothstep(0.08, 0.88, exposure)) + 0.05 * density;
            float3 bright = pow(pigment, thickness) * mix(0.86, 1.0, smoothstep(0.0, 0.5, light));
            float inGate = mix(0.20, 0.40, smoothstep(0.42, 0.98, exposure));
            float3 dim = pow(pigment, 1.45) * mix(0.35, inGate, smoothstep(0.30, 0.66, light));
            gel = mix(bright, dim, dark);
        }
        float3 image = mix(gel, dye, ink);
        color = mix(acetate, image, opening);
        float clear = mix(frame == 0 ? 0.76 : 0.88, 1.0, solid);
        alpha = mix(alpha, mix(clear, 1.0, ink), opening);
    }
    float through = ink * (1 - opening) * (1 - faces);
    color = mix(color, float3(inks[0].rgb), through * 0.13);

    float cup = q.y / halfHeight;
    float2 ripple = float2(drift(q / 39), drift(q / 31 + 3)) * 0.022;
    float3 normal = normalize(float3(sin(s.lean) + ripple.x, 0.07 * cup * cup * cup + ripple.y, s.facing + 0.02));
    float2 gloss = reflections(normal, p, tilt);
    float grazing = pow(1.0 - s.facing, 3.0);
    float still = ink * opening;
    float sheen = gloss.x * mix(0.52, 0.40, opening) * mix(1.0, 0.72, dark);
    float3 reflected = float3(1.0, 0.985, 0.95) * sheen + float3(0.66, 0.79, 0.95) * (0.34 * gloss.y + 0.20 * grazing);
    reflected += marks.x * (0.055 + 0.62 * gloss.x) * float3(1, 0.99, 0.96) * mix(1.0, 0.6, opening);
    color = color * mix(1.0, 0.42 + 0.58 * s.facing, 1 - 0.2 * dark);
    color = mix(color, color + reflected * (1.06 - color), 1 - still);
    color *= 1 - 0.42 * marks.y * (1 - still);

    float2 wall = float2(hole.x, hole.y * sign(q.y));
    float2 toward = -normalize(wall / perforation + 1e-4);
    float lit = saturate(dot(toward, normalize(float2(-0.5, -0.86))));
    float cutEdge = 1.0 - smoothstep(0.25, 1.25, abs(cut + 0.55));
    color = mix(color, mix(float3(0.62, 0.60, 0.58), float3(0.40, 0.41, 0.44), dark), cutEdge * (0.16 + 0.74 * lit));
    float ends = 1.0 - smoothstep(0.2, 1.5, abs(outer + 0.65));
    float upper = mix(0.86, 0.40, smoothstep(-90.0, 90.0, p.y));
    color = mix(color, mix(float3(0.80, 0.79, 0.76), float3(0.52, 0.54, 0.57), dark), ends * upper);

    float total = cover * alpha;
    return half4(half3(color) * half(total), half(total + (1 - cover) * shade));
}

// Compile the original pitch separately so the picker and full-width rolls keep the same rounding.
[[ stitchable ]]
half4 moodFilm(float2 position, SwiftUI::Layer content, float2 size, float scale, float travel,
               float2 bend, float2 tilt, float dark, float faces, float solid, float engaged, float photoPitchScale,
               texture2d<half> atlas, device const half4 *inks, int inkCount) {
    return renderFilm<false>(position, content, size, scale, travel, bend, tilt, dark, faces, solid, engaged,
                             photoPitchScale, atlas, inks, inkCount);
}

[[ stitchable ]]
half4 spacedPhotoFilm(float2 position, SwiftUI::Layer content, float2 size, float scale, float travel,
               float2 bend, float2 tilt, float dark, float faces, float solid, float engaged, float photoPitchScale,
               texture2d<half> atlas, device const half4 *inks, int inkCount) {
    return renderFilm<true>(position, content, size, scale, travel, bend, tilt, dark, faces, solid, engaged,
                            photoPitchScale, atlas, inks, inkCount);
}

namespace gate {
static inline float join(float a, float b, float fillet) {
    float h = max(fillet - abs(a - b), 0.0) / fillet;
    return min(a, b) - h * h * fillet * 0.25;
}

static inline float outline(float2 p) {
    float2 a = abs(p);
    float plate = latch::bevel(p, float2(91, 76.6), 6);
    float leg = latch::bevel(a - float2(85.4, 60), float2(5.1, 62), 2);
    float foot = latch::bevel(a - float2(87, 121), float2(10.5, 8.5), 5);
    return join(join(plate, leg, 5), foot, 7);
}

static inline float aperture(float2 p) {
    return latch::bevel(p, float2(77, 68.4), 4.5);
}
}

/// The machined frame that holds the selected exposure over the doodle.
[[ stitchable ]]
half4 moodGate(float2 position, float2 size, float scale, float2 tilt, float dark) {
    using namespace gate;
    float2 p = (position - size * 0.5) / scale;
    float pixel = 0.36 / scale;
    float opening = aperture(p);
    float body = max(outline(p), -opening);
    if (body > pixel) return 0;

    float2 e(0.35, 0);
    float2 outward(outline(p + e.xy) - outline(p - e.xy), outline(p + e.yx) - outline(p - e.yx));
    float2 inward(aperture(p + e.xy) - aperture(p - e.xy), aperture(p + e.yx) - aperture(p - e.yx));
    outward = normalize(outward + 1e-5);
    inward = normalize(inward + 1e-5);
    float outerBevel = smoothstep(-2.0, -0.2, outline(p));
    float innerBevel = 1.0 - smoothstep(2.4, 3.4, opening);
    float2 lean = outward * outerBevel * 0.95 - inward * innerBevel * 1.25;
    float3 n = normalize(float3(lean + p * float2(0.0011, 0.0016), 1));
    float3 metal = latch::chrome(n, tilt, 0, 0.5) * mix(0.60, 0.50, dark);

    float worn = max(outerBevel, innerBevel);
    metal += (1 - worn) * (0.075 * latch::grain(floor(p * float2(0.10, 3.4))) + 0.04 * latch::grain(floor(p * 3)));
    float seam = 1.0 - smoothstep(0.0, 0.55, abs(opening - 3.5));
    metal *= 1 - 0.55 * seam;

    float2 index = float2(p.x, p.y + 72.8);
    float notch = max(abs(index.x) * 0.86 + index.y * 0.5 - 1.5, -index.y - 2.0);
    metal = mix(metal, float3(0.80, 0.07, 0.05) * (0.75 + 0.5 * saturate(-index.y)), 1.0 - smoothstep(-0.3, 0.3, notch));

    float2 bolt = p - sign(p) * float2(87, 122);
    if (length(bolt) < 5.2) {
        float3 key = latch::keyLight(tilt);
        metal = mix(metal, latch::screw(bolt * 0.9, key, sign(p.x * p.y) * 0.62 + 0.2 * sign(p.x)),
                    1.0 - smoothstep(4.7, 5.2, length(bolt)));
    }
    float edge = 1.0 - smoothstep(-pixel, pixel, body);
    return half4(half3(metal), 1) * half(edge);
}
