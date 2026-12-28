#include "coordinate_hash.hpp"
#include "extension.hpp"
#include "island_survey.hpp"
#include "woodland.hpp"
#include "island_districts.hpp"
#include "overview_ground.hpp"
#include "geography.hpp"
#include "terrain_resources.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <godot_cpp/classes/fast_noise_lite.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <map>

namespace godot {
namespace {
using Address = std::pair<int32_t, int32_t>;
using Sample = std::array<Color, 4>;
float height_channel(double height) {
    const float value = float(0.5 + std::clamp(height / 256.0, -1.0, 1.0) * 0.5);
    // Reserve adjacent byte values on either side of the shader's 0.5
    // shoreline. Exact sea level is water, even if Image rounds to nearest.
    return height > 0 ? std::max(value, 128.0f / 255.0f) : std::min(value, 127.0f / 255.0f);
}
int32_t floor_div(int32_t a, int32_t b) {
    int32_t q = a / b;
    return q - (a % b < 0 ? 1 : 0);
}
int32_t wrap(int32_t a, int32_t b) {
    return a - floor_div(a, b) * b;
}
struct Field {
    std::map<Address, PackedColorArray> chunks;
    int32_t scale = 1;
    bool detail = false;
    Field() = default;
    Field(const Array &levels, int32_t stride) {
        if (levels.is_empty())
            return;
        int32_t level = 0;
        while (level + 1 < levels.size() && 4 * scale < stride) {
            ++level;
            scale *= 2;
        }
        detail = stride <= 2;
        load(levels[level]);
    }
    void load(const Dictionary &data) {
        Array keys = data.keys();
        for (int64_t i = 0; i < keys.size(); ++i) {
            Vector2i key = keys[i];
            chunks[{key.x, key.y}] = data[key];
        }
    }
    Color at(Vector2i grid, int32_t channel) const {
        auto found = chunks.find({floor_div(grid.x, 8), floor_div(grid.y, 8)});
        if (found == chunks.end())
            return Color(0, 0, 0, 0);
        int32_t i = channel * 64 + wrap(grid.y, 8) * 8 + wrap(grid.x, 8);
        return i < found->second.size() ? found->second[i] : Color(0, 0, 0, 0);
    }
    void tint(Sample &result, Vector2i point) const {
        const auto found = chunks.find({floor_div(point.x, 32), floor_div(point.y, 32)});
        if (found == chunks.end() || found->second.size() < ew::chart::palette) return;
        const auto data = found->second.ptr();
        const float material = ew::chart::index(data, wrap(point.y, 32) * 32 + wrap(point.x, 32));
        if (material == ew::chart::sea) return;
        result[0].b = material == ew::chart::sand ? 1.f : 0.f;
        if (material < 1 || material > found->second.size() - ew::chart::palette) return;
        const Color ink = data[ew::chart::palette + int(material) - 1];
        // The averaged slope is premultiplied by non-sand coverage.
        const float coverage = result[2].a;
        result[3] = coverage > .001f ? result[3] / coverage : Color(.5, 1, .5);
        result[3].a = ink.a;
        result[2] = Color(ink.r, ink.g, ink.b, 1.f);
    }
    Sample sample(Vector2i point) const {
        const int32_t period = 4 * scale;
        Vector2i first(floor_div(point.x, period), floor_div(point.y, period));
        float wx = float(wrap(point.x, period)) / period - 0.5f;
        float wy = float(wrap(point.y, period)) / period - 0.5f;
        if (wx < 0) {
            --first.x;
            wx += 1;
        }
        if (wy < 0) {
            --first.y;
            wy += 1;
        }
        Sample result;
        for (int32_t channel = 0; channel < 4; ++channel) {
            result[channel] =
                at(first, channel)
                    .lerp(at(first + Vector2i(1, 0), channel), wx)
                    .lerp(at(first + Vector2i(0, 1), channel).lerp(at(first + Vector2i(1, 1), channel), wx),
                          wy);
        }
        if (detail) tint(result, point);
        return result;
    }
};
struct Island {
    Vector2i origin;
    Field fields;
};
struct Region {
    PackedInt32Array owners;
    std::map<int32_t, Island> islands;
};
} // namespace

// Distribute one planted crown across the four-cell bins, including adjacent
// chunks. Each cached base chunk is copied on its first write, never per bin.
Dictionary TerrainKernel::overview_canopy(const Dictionary &base, const Array &roots, double scale) {
    if (roots.is_empty()) return base;
    if (!(scale > 0.0)) return {};
    Field field;
    field.load(base);
    for (const Variant &entry : roots) {
        const Vector2i root = entry;
        const Vector2i grid(floor_div(root.x, 4), floor_div(root.y, 4));
        const Vector2 center((wrap(root.x, 4) + .5) / 4 - .5, (wrap(root.y, 4) + .5) / 4 - .5);
        const int left = center.x < 0 ? -2 : -1, top = center.y < 0 ? -2 : -1;
        for (int y = top; y < top + 4; ++y) for (int x = left; x < left + 4; ++x) {
            const Vector2i bin = grid + Vector2i(x, y);
            auto dest = field.chunks.find({floor_div(bin.x, 8), floor_div(bin.y, 8)});
            if (dest == field.chunks.end() || dest->second.size() < 64) continue;
            const auto d2 = Vector2(x, y).distance_squared_to(center);
            dest->second[wrap(bin.y, 8) * 8 + wrap(bin.x, 8)].r += std::exp(-d2 * 2.0 / (scale * scale)) * .85;
        }
    }
    Dictionary result;
    for (const Variant &key : base.keys()) {
        const Vector2i p = key;
        result[p] = field.chunks.at({p.x, p.y});
    }
    return result;
}

Dictionary TerrainKernel::overview_raster(Vector2i origin, Vector2i size, int64_t stride, const Array &known,
                                          const Dictionary &chunks, const Array &ownerships,
                                          const PackedFloat32Array &heights, bool procedural) {
    const int64_t count = int64_t(size.x) * size.y;
    if (size.x <= 0 || size.y <= 0 || count > 1048576 || stride <= 0 ||
        (procedural && heights.size() != count))
        return {};
    // Streamed maps supply a sampled grid. Finite previews share one complete
    // survey across scales, retaining the legacy tile-only path for hand maps.
    const ew::IslandSurvey island(heights);
    if (!procedural && !island.valid(heights.size())) return {};
    const bool surveyed = procedural || !heights.is_empty();
    Field loaded(known, int32_t(stride));
    std::map<Address, PackedInt32Array> terrain;
    if (surveyed || known.is_empty()) {
        Array keys = chunks.keys();
        for (int64_t i = 0; i < keys.size(); ++i) {
            Vector2i key = keys[i];
            Dictionary chunk = chunks[key];
            terrain[{key.x, key.y}] = chunk["terrain"];
        }
    }
    std::vector<Region> regions;
    for (int64_t i = 0; i < ownerships.size(); ++i) {
        Dictionary source = ownerships[i];
        Region region;
        region.owners = source["owners"];
        Dictionary islands = source["islands"];
        Array keys = islands.keys();
        for (int64_t j = 0; j < keys.size(); ++j) {
            Dictionary island = islands[keys[j]];
            Rect2i bounds = island["bounds"];
            region.islands.emplace(int32_t(int64_t(keys[j])),
                                   Island{bounds.position, Field(island["fields"], int32_t(stride))});
        }
        regions.push_back(std::move(region));
    }
    std::array<PackedColorArray, 4> pixels;
    std::array<Color *, 4> output;
    for (int c = 0; c < 4; ++c) {
        pixels[c].resize(count);
        output[c] = pixels[c].ptrw();
    }
    for (int32_t y = 0; y < size.y; ++y)
        for (int32_t x = 0; x < size.x; ++x) {
            const int64_t i = int64_t(y) * size.x + x;
            Vector2i point = origin + Vector2i(x, y) * int32_t(stride);
            Sample value = {Color(0, 0, 0, 0), Color(0, 0, 0, 0), Color(0, 0, 0, 0), Color(0, 0, 0, 0)};
            double height = procedural ? heights[i] : island.at(point.x, point.y);
            if (!surveyed) {
                value = loaded.sample(point);
                height = (double(value[0].a) - 0.5) * 64.0;
            }
            for (const auto &region : regions) {
                if (i >= region.owners.size())
                    continue;
                auto found = region.islands.find(region.owners[i]);
                if (found != region.islands.end()) {
                    value = found->second.fields.sample(point - found->second.origin);
                    break;
                }
            }
            auto override = terrain.find({floor_div(point.x, 32), floor_div(point.y, 32)});
            if (override != terrain.end()) {
                value = loaded.sample(point);
                int32_t local = wrap(point.y, 32) * 32 + wrap(point.x, 32);
                if (local < override->second.size())
                    height = override->second[local] != 1 ? std::max(height, 1.0) : std::min(height, -1.0);
            }
            value[0].r = std::clamp(value[0].r, 0.0f, 1.0f);
            value[0].a = height_channel(height);
            for (int c = 0; c < 4; ++c)
                output[c][i] = value[c];
        }
    Dictionary result;
    result["fields"] = pixels[0];
    result["structures"] = pixels[1];
    result["pigments"] = pixels[2];
    result["normals"] = pixels[3];
    return result;
}

namespace {
using ew::woodland::smooth;
using ew::woodland::mix;
int ground_kind(Vector2i p, int64_t seed, double elevation, double coast, double pool, double cover,
                bool wet_ground) {
    Vector2i block(floor_div(p.x, 8), floor_div(p.y, 8));
    int64_t key = ew::coordinate_hash(block.x, block.y, seed + 31711);
    Vector2i size(1 + (key % 5 == 0), 1 + ((key >> 5) % 7 == 0));
    Vector2i start = block * 8 + Vector2i(1 + (key >> 10) % (7 - size.x), 1 + (key >> 16) % (7 - size.y));
    if (!Rect2i(start, size).has_point(p) || ((key >> 22) & 255) > 150)
        return 0;
    double exposed = 1 - smooth(2, 15, coast), damp = 1 - smooth(1, 7, pool);
    double climate = ew::districts::soil_noise(p, 83021, 24, seed);
    double rock = ew::districts::stone_at(p, elevation, seed);
    rock *= smooth(2, 5, coast) * (1 - damp * .85);
    double dry = exposed * std::clamp(.65 + climate * 1.6, .1, 1.0) * (1 - damp);
    double wet = std::max(damp * .88, wet_ground ? .66 : 0.0);
    double litter = std::clamp((cover - .4) * 1.2, 0.0, 1.0);
    double scrub = std::clamp(dry * .55 + rock * .65 + climate * .2 - cover * .3, 0.0, 1.0);
    // GDScript stores these in Vector4 before applying its categorical tests.
    Vector4 a(rock, dry, wet, litter), b(scrub, 0, 0, 0);
    int selected = 0;
    if (a.y > .55)
        selected = 1;
    if (b.x > .55)
        selected = 2;
    if (a.w > .20)
        selected = a.w < .5 ? 7 : (a.w < .85 ? 4 : 8);
    if (a.z > .48)
        selected = 3;
    if (a.x > .35)
        selected = a.x < .85 ? 9 : 5;
    return selected;
}
} // namespace
Dictionary TerrainKernel::overview_stand(const Dictionary &source, const Array &noise,
                                         const PackedColorArray &palette) {
    const int32_t size = source.get("size", 0);
    const PackedByteArray land = source.get("land", PackedByteArray()),
                          coast = source.get("coast", PackedByteArray()),
                          pool = source.get("pool", PackedByteArray());
    const PackedFloat32Array heights = source.get("heights", PackedFloat32Array());
    const int64_t count = int64_t(size) * size;
    if (size < 8 || count > 16777216 || land.size() != count || coast.size() != count ||
        pool.size() != count || heights.size() != count || noise.size() != 7 || palette.size() < 10)
        return {};
    std::array<Ref<FastNoiseLite>, 7> fields;
    for (int i = 0; i < 7; ++i) {
        fields[i] = noise[i];
        if (fields[i].is_null())
            return {};
    }
    const Vector2i center = source["center"];
    const double clearing = source["clearing"],
                 density = source["tree_density"], spacing = source["tree_spacing"],
                 mud = source["mud_density"], tree_scale = source["tree_scale"];
    const int64_t seed = source["seed"];
    const ew::woodland::Stand woodland(source, fields.data());
    const bool mapped = source.has("district_origin") && palette.size() > ew::districts::Cinder;
    const Vector2i origin = source.get("district_origin", Vector2i());
    const bool cold = source.get("district_cold", false);
    const bool planted = mapped && bool(source.get("district_stands", false));
    const double closed_canopy = source.get("closed_canopy", 0.0);
    auto is_land = [&](int x, int y) {
        return x >= 0 && y >= 0 && x < size && y < size && land[y * size + x] != 0;
    };
    auto reserved = [&](Vector2i p, int margin) {
        return double((p - center).length_squared()) <= (clearing + margin) * (clearing + margin);
    };
    Dictionary result;
    for (int y = 2; y < size; y += 4)
        for (int x = 2; x < size; x += 4) {
            if (!is_land(x, y))
                continue;
            Vector2i coords(x / 32, y / 32), p(x, y);
            if (!result.has(coords)) {
                PackedColorArray empty;
                empty.resize(256);
                empty.fill(Color(0, 0, 0, 0));
                result[coords] = empty;
            }
            double value = fields[5]->get_noise_2d(x, y) + fields[6]->get_noise_2d(x, y) * .08;
            bool wet = mud > 0 && value > .44 - (mud - 1) * .12 && !reserved(p, 4);
            double suitability = wet ? .30 : mix(.65, 1.12, smooth(-.25, .30, value));
            const int cell = y * size + x;
            ew::districts::Landscape place{};
            double stand = woodland.density(Vector2(x, y), suitability);
            if (mapped) {
                place = ew::districts::landscape_at(origin + p, seed, heights[cell], coast[cell] + 1, pool[cell] + 1);
                if (planted) {
                    const double opening = fields[2]->get_noise_2d(x, y);
                    stand = ew::districts::stand_cover(place, stand, woodland.regional ? woodland.gain : 1.0, opening);
                    stand *= ew::districts::clearing_edge(Vector2(p - center), int(clearing), opening);
                }
            }
            double probability = density * stand * suitability;
            if (reserved(p, 0) || !is_land(x - 4, y) || !is_land(x + 4, y) || !is_land(x, y - 4) ||
                !is_land(x, y + 4))
                probability = 0;
            double coverage = probability /
                              (1 + probability * 3.14159265358979323846 * spacing * spacing * .5) * 21.4 *
                              tree_scale * tree_scale;
            if (closed_canopy > 0) {
                // Short stems can share crown space. Estimate visible ink after overlap.
                double stems = std::min(probability, 1.0) /
                               (1.0 + probability * 1.57 * std::max(0.0, spacing * spacing - 1));
                coverage = mix(coverage, 1.0 - std::exp(-stems * 2.15), closed_canopy);
            }
            PackedColorArray values = result[coords];
            int index = (y % 32 / 4) * 8 + x % 32 / 4;
            values.set(index, Color(std::clamp(coverage, 0.0, 1.0), wet ? 1.0 : 0.0, 0, 1));
            int kind = ground_kind(p, seed, heights[cell], coast[cell], pool[cell], coverage, wet);
            if (mapped && !wet) {
                // Approximate only the canopy beneath this four-cell sample.
                // The terrain itself follows the same geographic field on foot.
                const float stone = ew::districts::stone_at(p, heights[cell], seed);
                const float growth = ew::districts::growth_at(p, seed);
                const float canopy = std::min(coverage, 1.0);
                kind = ew::districts::district_cover(place, kind, stone, canopy * 1.3f, canopy * .65f, cold, growth);
            }
            values.set(index + 128, palette[kind]);
            double dx = (double(heights[cell + 1]) - heights[cell - 1]) * (-.068);
            double dy = (double(heights[cell + size]) - heights[cell - size]) * (-.068);
            Vector3 normal = Vector3(std::clamp(dx, -.32, .32), 1, std::clamp(dy, -.32, .32)).normalized();
            values.set(index + 192, Color(normal.x * .5 + .5, normal.y * .5 + .5, normal.z * .5 + .5,
                                          ew::districts::season_weight(kind)));
            result[coords] = values;
        }
    return result;
}

Dictionary TerrainKernel::overview_preview(Vector2i origin, Vector2i size, int64_t stride, int64_t seed,
                                           const Array &regions, const Dictionary &settings,
                                           double tree_scale) {
    std::lock_guard<std::recursive_mutex> resource_guard(ew::terrain_resource_mutex());
    const int64_t count = int64_t(size.x) * size.y;
    if (size.x < 1 || size.y < 1 || count > 1048576 || stride < 1)
        return {};
    // Immediate map coverage uses the shared regional elevation/identity field.
    // Finished per-island coasts, ponds and habitat mips replace it atomically.
    // This is a temporary loading surface, never simulation or final geography.
    ew::geography::OceanField geography(seed, regions);
    const double scale = settings.get("forest_scale", 45.0), density = settings.get("tree_density", .1),
                 spacing = settings.get("tree_spacing", 2.5);
    struct Stand {
        Rect2i bounds;
        Vector2i center;
        std::array<Ref<FastNoiseLite>, 7> fields;
    };
    struct Province {
        Rect2i bounds;
        std::map<int, Stand> stands;
    };
    std::vector<Province> provinces;
    Rect2i area(origin, (size - Vector2i(1, 1)) * int32_t(stride) + Vector2i(1, 1));
    const int salts[] = {41, 47, 53, 59, 61, 24, 25};
    const double scales[] = {scale, scale * .40, scale * .55, scale * .8, scale * .8, 28.0, 7.0};
    const int octaves[] = {3, 2, 2, 2, 2, 3, 2};
    for (int r = 0; r < regions.size(); ++r) {
        Dictionary region = regions[r];
        Province province;
        province.bounds = region["bounds"];
        Array recipes = region["landforms"];
        for (int j = 0; j < recipes.size(); ++j) {
            Dictionary recipe = recipes[j];
            Rect2i bounds = recipe["bounds"];
            if (!bounds.intersects(area))
                continue;
            Stand stand;
            stand.bounds = bounds;
            stand.center = recipe["center"];
            int64_t recipe_seed = recipe["seed"];
            for (int i = 0; i < 7; ++i) {
                stand.fields[i].instantiate();
                stand.fields[i]->set_seed((recipe_seed + int64_t(salts[i]) * 104729) % 2147483647);
                stand.fields[i]->set_frequency(1.0 / scales[i]);
                stand.fields[i]->set_fractal_octaves(octaves[i]);
                stand.fields[i]->set_fractal_gain(.5);
            }
            province.stands.emplace(int64_t(recipe["code"]), std::move(stand));
        }
        provinces.push_back(std::move(province));
    }
    std::array<PackedColorArray, 4> pixels;
    std::array<Color *, 4> output;
    for (int i = 0; i < 4; ++i) {
        pixels[i].resize(count);
        pixels[i].fill(Color(0, 0, 0, 0));
        output[i] = pixels[i].ptrw();
    }
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x) {
            int i = y * size.x + x;
            Vector2i p = origin + Vector2i(x, y) * int32_t(stride);
            auto surface = geography.surface(p);
            double coverage = 0;
            if (surface.height > 0) {
                for (auto &province : provinces) {
                    if (!province.bounds.has_point(p))
                        continue;
                    auto found = province.stands.find(surface.feature);
                    if (found == province.stands.end())
                        continue;
                    auto &stand = found->second;
                    auto &n = stand.fields;
                    Vector2 pos(p - stand.bounds.position);
                    Vector2 displaced =
                        pos + Vector2(n[3]->get_noise_2dv(pos), n[4]->get_noise_2dv(pos)) * (scale * .16);
                    double moisture = n[5]->get_noise_2dv(pos) + n[6]->get_noise_2dv(pos) * .08;
                    double suitability = mix(.65, 1.12, smooth(-.25, .30, moisture));
                    double field =
                        n[0]->get_noise_2dv(displaced) * .72 + n[1]->get_noise_2dv(displaced) * .28;
                    double edge = smooth(-.18, .24, field - std::max(0.0, 1 - suitability) * .22);
                    double opening = smooth(.04, .30, n[2]->get_noise_2dv(displaced));
                    double probability =
                        density * (.008 + .992 * std::pow(edge, 1.35) * (1 - .97 * opening)) * suitability;
                    coverage = probability /
                               (1 + probability * 3.14159265358979323846 * spacing * spacing * .5) * 21.4 *
                               tree_scale * tree_scale;
                    coverage *= smooth(0, 6, surface.height);
                    break;
                }
                // Unsurveyed land uses the geographic meadow in the shader.
            }
            output[0][i] = Color(std::clamp(coverage, 0.0, 1.0), 0, 0, height_channel(surface.height));
        }
    Dictionary result;
    result["fields"] = pixels[0];
    result["structures"] = pixels[1];
    result["pigments"] = pixels[2];
    result["normals"] = pixels[3];
    return result;
}

// Measure distance to the zero crossings, in texels. An R8 channel gives the
// shader the same fine nib at every scale without a separate outline sprite.
namespace {
PackedByteArray coast_ink(Vector2i size, const std::vector<float> &height) {
    const int count = size.x * size.y;
    constexpr int radius = 6;
    std::vector<float> squared(count, radius * radius);
    auto crossing = [&](int x, int y, int dx, int dy) {
        const int i = y * size.x + x;
        const float a = height[i], b = height[i + dy * size.x + dx];
        if ((a > 0) == (b > 0)) return;
        float t = a / (a - b);
        int left = std::max(0, x-radius), right = std::min(size.x-1, x+radius);
        for (int py = std::max(0, y-radius); py <= std::min(size.y-1, y+radius); ++py) {
            float v = (py-y) - t*dy;
            auto row = squared.data() + py * size.x;
            for (int px = left; px <= right; ++px) {
                float u = (px-x) - t*dx;
                row[px] = std::min(row[px], u*u + v*v);
            }
        }
    };
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x) {
            if (x + 1 < size.x) crossing(x, y, 1, 0);
            if (y + 1 < size.y) crossing(x, y, 0, 1);
        }
    PackedByteArray result;
    result.resize(count);
    auto bytes = result.ptrw();
    for (int i = 0; i < count; ++i) {
        int distance = std::clamp(int(std::round(std::sqrt(squared[i]) * (127.5 / radius))), 1, 127);
        bytes[i] = height[i] > 0 ? 128 + distance : 127 - distance;
    }
    return result;
}
} // namespace

PackedByteArray TerrainKernel::overview_contours(Vector2i size, const PackedByteArray &rgba,
                                                 Vector2i corner, int64_t stride, int64_t divisions,
                                                 int64_t seed, const Array &regions, double complexity) {
    const int64_t count = int64_t(size.x) * size.y;
    // A complete chart at 256 cells per texel includes a one-texel
    // gutter on all four sides. Retain the separate output limit below.
    constexpr int64_t max_chart_samples = (786432 / 256 + 2) * (196608 / 256 + 2);
    if (size.x < 1 || size.y < 1 || count > max_chart_samples || rgba.size() != count * 4 ||
        (divisions != 1 && divisions != 2 && divisions != 4) || count * divisions * divisions > 8388608 ||
        stride < 1 || stride > 1024 || stride % divisions ||
        std::abs(int64_t(corner.x)) + size.x * stride > 1000000000 ||
        std::abs(int64_t(corner.y)) + size.y * stride > 1000000000 ||
        !std::isfinite(complexity) || complexity < 0 || complexity > 1)
        return {};
    auto source = rgba.ptr();
    std::vector<float> height(count * divisions * divisions);
    if (divisions == 1) {
        for (int i = 0; i < count; ++i)
            height[i] = source[4*i + 3] - 127.5f;
        return coast_ink(size, height);
    }
    // The atlas holds area averages. Trace only its mixed cells and their
    // immediate neighbours with the very same shore sampler used by island_grid.
    // Inland and open water cost a fill, independent of island generation.
    const Vector2i fine = size * int(divisions);
    const int step = stride / divisions;
    {
        std::lock_guard<std::recursive_mutex> lock(ew::terrain_resource_mutex());
        ew::geography::OceanField field(seed, regions);
        for (int y = 0; y < size.y; ++y) {
            for (int x = 0; x < size.x; ++x) {
                const int i = y * size.x + x;
                const int cover = source[4*i + 3];
                bool edge = cover > 0 && cover < 255;
                for (int j = std::max(0, y-1); !edge && j <= std::min(y+1, size.y-1); ++j) {
                    for (int k = std::max(0, x-1); k <= std::min(x+1, size.x-1); ++k)
                        edge |= source[4*(j*size.x+k) + 3] != cover;
                }
                for (int dy = 0; dy < divisions; ++dy) {
                    const int fy = y*divisions + dy;
                    auto dst = height.data() + fy*fine.x + x*divisions;
                    if (!edge) {
                        std::fill_n(dst, divisions, cover - 127.5f);
                        continue;
                    }
                    for (int dx = 0; dx < divisions; ++dx) {
                        const int fx = x*divisions + dx;
                        Vector2i p = corner + Vector2i(fx*step + step/2, fy*step + step/2);
                        dst[dx] = field.sample(p, complexity);
                    }
                }
            }
        }
    }
    return coast_ink(fine, height);
}

} // namespace godot
