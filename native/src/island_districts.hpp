#pragma once
#include "coordinate_hash.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector2i.hpp>
#include <godot_cpp/variant/vector3.hpp>

namespace ew::districts {
using godot::Vector2i;
using godot::Vector3;

// A district can cross several screens and many chunk edges. Sample in
// geographic cells so survey, foot travel and chart all see the same ground.
// Both oblique lattices close exactly at the longitude seam.
enum District { Common, Fen, Ridge, Downs, Grove, Strand };
enum Bedrock { Sandstone, Limestone, Volcanic };

struct Landscape {
    int district;
    float strength;
    float grain;
    float stone;
    float shelter;

    Bedrock bedrock() const {
        return stone < -.28f ? Volcanic : (stone > .29f ? Sandstone : Limestone);
    }
};

inline float ramp(float t) {
    t = std::clamp(t, 0.f, 1.f);
    return t * t * (3.f - 2.f * t);
}

inline Vector3 countryside(int64_t x, int64_t y, int period, int64_t seed) {
    constexpr int circumference = 1572864;
    auto divide = [period](int64_t a) { return a / period - (a < 0 && a % period != 0); };
    const int64_t ix = divide(x), iy = divide(y);
    const float u = ramp(float(x - ix * period) / period);
    const float v = ramp(float(y - iy * period) / period);
    auto sample = [period, seed](int64_t a, int64_t b) {
        const int n = circumference / period;
        const auto h = ew::coordinate_hash((a % n + n) % n, (b % n + n) % n, seed);
        return Vector3(h & 1023, (h >> 10) & 1023, (h >> 20) & 1023) / 511.5f - Vector3(1,1,1);
    };
    return sample(ix,iy).lerp(sample(ix+1,iy),u).lerp(sample(ix,iy+1).lerp(sample(ix+1,iy+1),u),v);
}

inline Landscape landscape_at(Vector2i cell, int64_t seed, float height, int coast, int pool) {
    const int64_t x = cell.x, y = cell.y;
    const Vector3 weather = countryside(2*x+y, 2*y-x, 128, seed ^ 14377);
    const Vector3 local = countryside(x-y, x+y, 32, seed ^ 72973);
    const Vector3 wind = countryside(x, y, 192, seed ^ 12829);
    const Vector3 field = weather + local * .42f + wind * .48f;
    const float low = 1.f - ramp(height / 24.f);
    const float high = ramp((height - 12.f) / 61.f);
    const float fresh = 1.f - ramp((pool - 1) / 10.f);
    const float sea = 1.f - ramp((coast - 2) / 11.f);
    const float moisture = field.x + .41f * low - .26f * high + 1.15f * fresh;
    // A broad, elevated spine is exposed on its shoulders. Break it up
    // with sheltered folds, so long ridges have a few wooded crossings.
    const float shelter = ramp((.43f - std::abs(local.x + .22f * weather.z)) * 3.2f)
                        * ramp(.8f - local.z * .9f) * ramp(.21f + high + .6f * field.y);
    const float rock = field.y + .49f * high - .18f * low - .85f * fresh - shelter;
    const float light = field.z - .42f * field.x + .17f * sea;
    Landscape result{Common, .19f, float(local.y), float(wind.y + weather.z * .4f), shelter};
    auto prefer = [&](int district, float score) {
        if (score > result.strength) {
            result.district = district;
            result.strength = score;
        }
    };
    prefer(Downs, light);
    prefer(Grove, -.88f * light + .17f * field.x);
    prefer(Grove, shelter * (.96f + .49f * moisture));
    prefer(Ridge, rock);
    prefer(Fen, moisture - .14f);
    if (coast <= 12) prefer(Strand, sea * .91f + .3f * field.y - fresh);
    return result;
}

// The survey and the distant chart use the same local soil field. Only
// landscape_at needs the world coordinate (the island offset plus the cell).
inline double soil_noise(Vector2i point, int64_t salt, int64_t period, int64_t seed) {
    auto floor_div = [](int64_t a, int64_t b) { return a / b - (a < 0 && a % b != 0); };
    const Vector2i first(floor_div(point.x, period), floor_div(point.y, period));
    godot::Vector2 t((point.x % period + period) % period, (point.y % period + period) % period);
    t /= period;
    t = t * t * (godot::Vector2(3, 3) - t * 2.0);
    std::array<double, 4> values;
    for (int i = 0; i < 4; ++i) values[i] = ew::coordinate_hash(first.x + i % 2, first.y + i / 2, seed + salt) / 2147483647.0 - .5;
    auto lerp = [](double a, double b, double weight) { return a + (b - a) * weight; };
    return lerp(lerp(values[0], values[1], t.x), lerp(values[2], values[3], t.x), t.y);
}

inline double stone_at(Vector2i p, double height, int64_t seed) {
    auto project = [](int64_t n) { return n / 100 - (n < 0 && n % 100 != 0); };
    Vector2i rock(project(int64_t(p.x) * 68 + int64_t(p.y) * 25),
                  project(int64_t(p.y) * 115 - int64_t(p.x) * 12));
    return std::clamp(.38 + soil_noise(rock, 70111, 31, seed) * 1.3 + std::min(height, 22.0) * .006, 0.0, 1.0);
}

inline double growth_at(Vector2i p, int64_t seed) {
    const Vector2i across(p.x - p.y, p.x + p.y);
    return soil_noise(p, 37181, 13, seed) * .66 + soil_noise(across, 91291, 8, seed) * .48;
}

// Numeric material IDs are shared with IslandGround.Kind and the terrain shader.
enum Ground { Meadow, Dry, Scrub, Wet, Litter, Rock, Trail, LightLitter, DeepLitter, Gravel, DampSoil,
              Rush = 16, Gold, Heath, Shale, Ochre, Chalk, Cinder };

// Average the response to daylight_palette.gdshaderinc's ground_dye alongside
// the pigments. Bare stone, soil and paths never receive a seasonal grass tint.
// Normal alpha holds this weight scaled to fit RGBA8. Pigment alpha covers land.
inline float season_weight(int kind) {
    switch (kind) {
        case Dry: return 1.f;
        case Meadow: return 1. / 1.12;
        case Scrub: return .54 / 1.12;
        case Wet: return .23 / 1.12;
        case Rush: return .21 / 1.12;
        case Gold: return .87 / 1.12;
        case Litter: case LightLitter: case DeepLitter: case Heath: return .48 / 1.12;
        default: return 0.f;
    }
}

inline int litter_layer(double amount) {
    return amount < .22 ? Meadow : (amount < .46 ? LightLitter : (amount < .92 ? Litter : DeepLitter));
}

inline int district_cover(Landscape place, int value, float stone, float crown,
                          float litter, bool cold, float growth) {
    // The large field describes the hillside. Break its interior into
    // swales and exposed patches using the same fertility as the plants.
    const float weight = place.strength + (stone - .5f) * .21f + place.grain * .12f;
    if (weight < .31f) return value;
    switch (place.district) {
        case Fen:
            if (crown > 1.3f && litter > .55f) return DeepLitter;
            return growth > -.14f && weight + growth > .59f ? Rush : Wet;
        case Ridge:
            if (crown > 1.1f) return value;
            if (place.shelter + growth > .54f) return Heath;
            if (growth < .12f && weight + stone * .28f - growth > .94f) {
                const float ledge = place.grain + .53f * (stone - .35f) - growth;
                if (ledge > .56f) {
                    constexpr Ground surface[] = {Ochre, Chalk, Cinder};
                    return surface[place.bedrock()];
                }
                return Shale;
            }
            return stone + growth > .68f ? Rock : Gravel;
        case Downs:
            if (crown > .65f && litter > .25f) return value;
            if (growth > .21f) return Meadow;
            return growth < .12f && weight - growth > .62f ? Gold : Dry;
        case Grove:
            if (litter > .26f) return litter_layer(litter);
            return growth > -.13f && weight + growth > .57f ? Heath : Scrub;
        case Strand:
            if (crown > .55f) return value;
            if (stone + place.grain * .27f - growth > .71f) return Gravel;
            return cold ? Scrub : Dry;
        default:
            return value;
    }
}

// Change stand structure over a walk, leaving the existing root competition,
// emergent-tree spacing and protected starting area in charge of each tree.
inline double stand_cover(Landscape place, double density, double maximum, double gap) {
    const double opening = ramp((place.strength - .43f) * 1.68f + float(gap) * .65f);
    switch (place.district) {
        case Ridge: return density * (1.0 - .94 * opening);
        case Downs: return density * (1.0 - .82 * opening);
        case Fen: return density * (1.0 - .54 * opening);
        case Grove: return density + .65 * (maximum - density) * opening;
        default: return density;
    }
}

// The radius promised by the world settings is a minimum. Extend into
// natural gaps and leave young trees and bushes on the irregular margins.
inline double clearing_edge(godot::Vector2 offset, int radius, double gap) {
    if (radius == 0 || offset.length_squared() > (radius + 18) * (radius + 18)) return 1.0;
    const float distance = offset.length() - radius;
    return ramp((distance - 1.f - float(gap) * 11.f) * .205f);
}
} // namespace ew::districts
