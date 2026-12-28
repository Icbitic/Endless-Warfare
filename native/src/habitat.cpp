#include "coordinate_hash.hpp"
#include "island_districts.hpp"
#include "overview_ground.hpp"
#include "extension.hpp"
#include "content_rules.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <vector>
#include <godot_cpp/variant/packed_vector4_array.hpp>

using namespace godot;
namespace {
constexpr int grid = 96, cells = grid * grid, field = 36, kind_side = field + 2;
constexpr int cell_pixels = 16, tile_area = cell_pixels * cell_pixels, side = field * cell_pixels;
constexpr int water = int(ew::Tile::WATER), tree = int(ew::Tile::TREE), mud = int(ew::Tile::MUD);
// One Vector4 per source chunk: cold, dry, humid, WorldClimate.Region.
// A wet subtropical chunk uses the equatorial ground cover.
enum Region { Equatorial, Subtropical, Temperate, Cold, Polar };
constexpr int climate_side = 3, climate_count = climate_side * climate_side;
int sample_index(int i) {
    constexpr int chunk = grid / climate_side;
    const int x = i % grid, y = i / grid;
    return (y / chunk) * climate_side + x / chunk;
}
const Vector4 *regional_climate(const Vector4 *samples, int i) {
    if (!samples) return nullptr;
    const Vector4 &sample = samples[sample_index(i)];
    return sample.w == Temperate ? nullptr : &sample;
}

using namespace ew::districts;
constexpr std::array<int, 17> layers{Dry, Gold, Scrub, Heath, LightLitter, Litter, DeepLitter, Wet, Rush, DampSoil, Rock, Shale, Gravel, Ochre, Chalk, Cinder, Trail};
int regional_cover(int value, real_t region, double stone, float crown, bool inland, double growth) {
    // Use connected shelves and canopy edges in place of scattered soil accents.
    if (value == Rock || value == Gravel || value == Dry || value == Scrub) value = Meadow;
    if (region >= Cold && inland) {
        // Heath takes hold in small pockets across the larger rock shelves.
        const double exposure = stone * .78 + .10 - crown * .07 - growth * .55;
        if (exposure > (region == Polar ? .72 : .79)) return Rock;
        if (exposure > (region == Polar ? .63 : .69)) return Gravel;
        if (exposure > .46 || (value == Meadow && growth > .16)) return Scrub;
    } else if (value == Meadow) {
        if (growth > .18) return Scrub;
        if (region == Subtropical && stone - growth > .55) return Dry;
    }
    return value;
}
int64_t floor_div(int64_t a, int64_t b) { return a / b - (a < 0 && a % b != 0); }
// Only a boundary cell can be the closest member of its surface
// to a point on the other side. This holds for both bank and clearance
// radii and avoids stamping a disk for every cell of the open ocean.
bool shoreline(const uint8_t *land, int i) {
    return (i >= grid && land[i - grid] != land[i]) ||
           (i < cells - grid && land[i + grid] != land[i]) ||
           (i % grid && land[i - 1] != land[i]) ||
           (i % grid < grid - 1 && land[i + 1] != land[i]);
}

const std::array<double, 81> &crown_weights() {
    static const auto weights = [] {
        std::array<double, 81> result{};
        for (int dy = -5; dy < 4; ++dy) for (int dx = -4; dx < 5; ++dx) {
            const double radial = Vector2(dx / 3.6, (dy + 1.0) / 3.4).length_squared();
            result[(dy + 5) * 9 + dx + 4] = std::pow(std::max(0.0, 1.0 - radial), 1.1);
        }
        return result;
    }();
    return weights;
}

PackedByteArray distances(const std::vector<int> &seeds, int reach) {
    PackedByteArray result;
    result.resize(cells);
    auto out = result.ptrw();
    std::fill_n(out, cells, uint8_t(255));
    auto queue = seeds;
    for (int i : seeds) out[i] = 0;
    for (size_t head = 0; head < queue.size(); ++head) {
        const int i = queue[head], x = i % grid, y = i / grid;
        if (out[i] >= reach) continue;
        for (const Vector2i d : {Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)}) {
            const int nx = x + d.x, ny = y + d.y, next = ny * grid + nx;
            if (nx < 0 || ny < 0 || nx >= grid || ny >= grid || out[next] != 255) continue;
            out[next] = out[i] + 1;
            queue.push_back(next);
        }
    }
    return result;
}
// A few bent blades and exposed seams in the interior of a material. Keep
// transition masks untouched. The upper bits modulate the local pigment,
// so wetness, the season and moving light still apply to every stroke.
void weathering(std::array<uint8_t, tile_area> &tile, int kind, uint32_t key) {
    using namespace ew::districts;
    const bool grass = kind == Gold;
    if (!grass && (kind < Shale || kind > Cinder)) return;
    if ((key & 31) >= (grass ? 6 : 4)) return;
    const int light = kind | 32, dark = kind | 64;
    const int sign = key & 32 ? 1 : -1;
    const int x = 3 + ((key >> 6) % 10), y = 4 + ((key >> 11) % 9);
    auto dab = [&](int u, int v, int ink) {
        if (u >= 0 && u < cell_pixels && v >= 0 && v < cell_pixels)
            tile[v * cell_pixels + u] = uint8_t(ink);
    };
    if (grass) {
        // Lean into the wind together. Let the larger blades carry a glint.
        const int count = 2 + ((key >> 15) % 3);
        for (int blade = 0; blade < count; ++blade) {
            const int tips = (key >> (17 + blade * 3)) & 7;
            const int u = x + sign * (blade * 2 - count), v = y - (tips & 1);
            dab(u, v, dark);
            dab(u + sign, v, dark);
            dab(u + sign, v - 1, light);
            if (tips > 2) dab(u + sign * 2, v - 2, light);
            if (tips == 7) dab(u + sign * 3, v - 3, light);
        }
        if (key & 64) {
            dab(x - 3, y + 3, dark);
            dab(x - 2, y + 2, light);
        }
    } else {
        const int length = 5 + ((key >> 16) % 8);
        const int split = 2 + ((key >> 20) % (length - 3));
        for (int i = 0; i < length; ++i) {
            const int u = x + i - length / 2;
            const int v = y - sign * ((i >= split) + (i > split));
            dab(u, v, dark);
            if (i > 0 && i + 1 < length) dab(u, v - 1, light);
            if (i == split || i == split - sign) dab(u, v - 2, light);
            if (i == split - sign && (key & (1 << 24))) dab(u, v + 1, dark);
        }
        if (key & (1 << 26)) {
            dab(x + 3, y + 3, dark);
            dab(x + 4, y + 3, dark);
            dab(x + 3, y + 2, light);
        }
    }
}

void without_flecks(std::array<uint8_t, tile_area> &pixels) {
    std::array<bool, tile_area> connected{};
    std::array<int, tile_area> queue{};
    int count = 4;
    for (int j = 0; j < 4; ++j) { queue[j] = std::array<int, 4>{0, cell_pixels - 1, tile_area - cell_pixels, tile_area - 1}[j]; connected[queue[j]] = true; }
    auto visit = [&](int pixel, bool fill) {
        for (int next : {pixel - cell_pixels, pixel + cell_pixels, pixel - 1, pixel + 1}) {
            if (next < 0 || next >= tile_area || (std::abs(next - pixel) != cell_pixels && next / cell_pixels != pixel / cell_pixels)) continue;
            if (!connected[next] && (fill || pixels[next] == pixels[pixel])) {
                connected[next] = true;
                if (fill) pixels[next] = pixels[pixel];
                queue[count++] = next;
            }
        }
    };
    for (int head = 0; head < count; ++head) visit(queue[head], false);
    if (count != tile_area) for (int head = 0; head < count; ++head) visit(queue[head], true);
}
}

Vector2i TerrainKernel::island_landscape(Vector2i cell, int64_t seed, double height, int64_t coast, int64_t pool) {
    const auto place = ew::districts::landscape_at(cell, seed, float(height), int(coast), int(pool));
    return Vector2i(place.district, place.bedrock());
}

Dictionary TerrainKernel::habitat_fields(Vector2i coords, const Array &chunks, int64_t map_size, bool overview) {
    const Vector2i base = coords * 32 - Vector2i(32, 32);
    PackedInt32Array tiles, plants, tree_sum, tree_disk;
    PackedFloat32Array heights, crowns;
    PackedByteArray land, muddy, blocked, objects, banks;
    tiles.resize(cells); plants.resize(cells); heights.resize(cells); crowns.resize(cells);
    land.resize(cells); muddy.resize(cells); blocked.resize(cells); objects.resize(cells);
    auto tile = tiles.ptrw(), plant = plants.ptrw();
    auto height = heights.ptrw(), crown = crowns.ptrw();
    auto on_land = land.ptrw(), on_mud = muddy.ptrw(), obstruction = blocked.ptrw(), occupied = objects.ptrw();
    std::fill_n(tile, cells, water); std::fill_n(plant, cells, -1);
    for (int y = 0; y < grid; ++y) for (int x = 0; x < grid; ++x) {
        const Vector2i p = base + Vector2i(x, y);
        if (map_size > 0 && (p.x < 0 || p.y < 0 || p.x >= map_size || p.y >= map_size)) tile[y * grid + x] = -1;
    }
    PackedByteArray ponds;
    ponds.resize(cells);
    auto pond = ponds.ptrw();
    for (const Variant &entry : chunks) {
        const Dictionary chunk = entry;
        const Vector2i offset = Vector2i(chunk["coords"]) * 32 - base;
        const PackedInt32Array source = chunk["terrain"];
        const PackedFloat32Array elevation = chunk["elevation"], relief = chunk["landform_height"];
        const PackedByteArray bodies = chunk["water_bodies"];
        if (source.size() != 1024 || bodies.size() != 1024 || (!elevation.is_empty() && elevation.size() != 1024) ||
            (!relief.is_empty() && relief.size() != 1024)) return {};
        for (int y = 0; y < 32; ++y) for (int x = 0; x < 32; ++x) {
            const int gx = offset.x + x, gy = offset.y + y;
            if (gx < 0 || gy < 0 || gx >= grid || gy >= grid) continue;
            const int i = gy * grid + gx, local = y * 32 + x;
            pond[i] = bodies[local];
            if (tile[i] < 0) continue;
            tile[i] = source[local];
            if (source[local] >= 0 && source[local] != water) {
                on_land[i] = 1;
                on_mud[i] = source[local] == mud;
                height[i] = std::max(0.0f, !relief.is_empty() ? relief[local] : (!elevation.is_empty() ? elevation[local] : 1.0f));
            }
        }
        const Dictionary overlays = chunk["objects"];
        for (const Variant &key : overlays.keys()) {
            const Vector3i local = key;
            const int x = offset.x + local.x, y = offset.y + local.y;
            if (x < 0 || y < 0 || x >= grid || y >= grid) continue;
            const int i = y * grid + x, id = int(overlays[key]);
            if (tile[i] < 0) continue;
            if (local.z == int(ew::Layer::PLANT)) plant[i] = id;
            if (local.z >= int(ew::Layer::PATH) && local.z < int(ew::Layer::PLANT) && id >= 0) {
                occupied[i] |= 1 << local.z;
                if (on_land[i]) obstruction[i] = 1;
            }
        }
    }
    tree_sum.resize((grid + 1) * (grid + 1)); tree_disk.resize(cells); banks.resize(cells);
    auto sums = tree_sum.ptrw(), disk = tree_disk.ptrw();
    auto bank = banks.ptrw();
    // Tree counts and near-bank placement are only consumed by the walk renderer.
    if (!overview) for (int y = 0; y < grid; ++y) for (int x = 0; x < grid; ++x) {
        const int i = y * grid + x, si = (y + 1) * (grid + 1) + x + 1;
        sums[si] = int(plant[i] == tree) + sums[si - 1] + sums[si - grid - 1] - sums[si - grid - 2];
        if (plant[i] == tree) for (int dy = -5; dy <= 5; ++dy) for (int dx = -5; dx <= 5; ++dx) {
            const int nx = x + dx, ny = y + dy;
            if (dx * dx + dy * dy <= 25 && nx >= 0 && ny >= 0 && nx < grid && ny < grid) ++disk[ny * grid + nx];
        }
        if (!on_land[i]) continue;
        bank[i] = 1;
        if (!shoreline(on_land, i)) continue;
        for (int dy = -6; dy <= 6; ++dy) for (int dx = -6; dx <= 6; ++dx) {
            const int nx = x + dx, ny = y + dy;
            if (dx * dx + dy * dy <= 36 && nx >= 0 && ny >= 0 && nx < grid && ny < grid)
                bank[ny * grid + nx] = 1;
        }
    }
    const auto &weights = crown_weights();
    std::vector<int> sea, fresh;
    for (int i = 0; i < cells; ++i) {
        if (!on_land[i]) (pond[i] ? fresh : sea).push_back(i);
        if (!on_land[i] || plant[i] != tree) continue;
        const int x = i % grid, y = i / grid;
        for (int dy = -5; dy < 4; ++dy) for (int dx = -4; dx < 5; ++dx) {
            const int nx = x + dx, ny = y + dy;
            if (nx < 0 || ny < 0 || nx >= grid || ny >= grid) continue;
            crown[ny * grid + nx] += weights[(dy + 5) * 9 + dx + 4];
        }
    }
    Dictionary result;
    if (overview) result["overview"] = true;
    result["land"] = land; result["mud"] = muddy; result["blocked"] = blocked;
    result["heights"] = heights; result["crowns"] = crowns; result["objects"] = objects;
    result["tiles"] = tiles; result["plants"] = plants;
    result["tree_sum"] = tree_sum; result["tree_disk"] = tree_disk; result["banks"] = banks; result["water_bodies"] = ponds;
    result["coast"] = distances(sea, 16); result["pools"] = distances(fresh, 12);
    return result;
}

double TerrainKernel::habitat_noise(Vector2i point, int64_t salt, int64_t period, int64_t seed) {
    if (period < 1 || period > 65536) return 0;
    return soil_noise(point, salt, period, seed);
}

Dictionary TerrainKernel::habitat_samples(Vector2i base, int64_t seed, int64_t leaf_volume,
        const Dictionary &fields) {
    const PackedVector4Array climates = fields.get("climate", PackedVector4Array());
    if (!climates.is_empty() && climates.size() != climate_count) return {};
    const auto zones = climates.is_empty() ? nullptr : climates.ptr();
    const PackedByteArray land = fields.get("land", PackedByteArray()), muddy = fields.get("mud", PackedByteArray()),
        blocked = fields.get("blocked", PackedByteArray()), coast = fields.get("coast", PackedByteArray()),
        pools = fields.get("pools", PackedByteArray());
    const PackedFloat32Array heights = fields.get("heights", PackedFloat32Array()),
        crowns = fields.get("crowns", PackedFloat32Array());
    if (land.size() != cells || muddy.size() != cells || blocked.size() != cells || coast.size() != cells ||
        pools.size() != cells || heights.size() != cells || crowns.size() != cells || leaf_volume < 0 || leaf_volume > 3) return {};
    PackedVector4Array material, relief;
    PackedFloat64Array litter, geology;
    material.resize(cells); relief.resize(cells); litter.resize(cells); geology.resize(cells);
    auto a = material.ptrw(), b = relief.ptrw();
    auto leaves = litter.ptrw(), rocks = geology.ptrw();
    const auto on_land = land.ptr(), on_mud = muddy.ptr(), occupied = blocked.ptr(), shore = coast.ptr(), pond = pools.ptr();
    const auto height = heights.ptr(), crown = crowns.ptr();
    if (std::find(on_land, on_land + cells, uint8_t(1)) != on_land + cells) {
        // Chart bins read the central chunk. Keep its full inputs (coast,
        // water and crowns), then shade just that chunk with a one-cell
        // border for the slope. Walking still uses all nine chunks.
        const int inset = fields.has("overview") ? grid / 3 : 0;
        constexpr int stride = grid + 2;
        std::array<double, stride * stride> surface;
        for (int y = inset - 1; y <= grid - inset; ++y) for (int x = inset - 1; x <= grid - inset; ++x) {
            const double actual = x >= 0 && y >= 0 && x < grid && y < grid ? height[y * grid + x] : 0.0;
            // Compress height for lighting only. A hard cap made the higher
            // parts of a ridge completely flat with a visible contour at 32.
            surface[(y + 1) * stride + x + 1] = actual * 3.68 / (32.0 + actual)
                + habitat_noise(base + Vector2i(x, y), 94043, 43, seed) * 1.5;
        }
        auto smooth = [](double from, double to, double value) {
            const double t = std::clamp((value - from) / (to - from), 0.0, 1.0);
            return t * t * (3.0 - 2.0 * t);
        };
        constexpr std::array<double, 4> volumes{0.0, .48, .86, 1.28};
        for (int y = inset; y < grid - inset; ++y) for (int x = inset; x < grid - inset; ++x) {
            const int i = y * grid + x, s = (y + 1) * stride + x + 1;
            if (!on_land[i]) continue;
            const Vector2i p = base + Vector2i(x, y);
            if (leaf_volume && !occupied[i] && crown[i] >= .18) {
                const double neighbours = (surface[s - 1] + surface[s + 1] + surface[s - stride] + surface[s + stride]) * .25;
                const double hollow = std::clamp((neighbours - surface[s]) * .7, 0.0, .16);
                const double broken = habitat_noise(p, 91291, 4, seed) * .24;
                leaves[i] = std::max(0.0, crown[i] * volumes[leaf_volume] + hollow + broken);
            }
            const double exposed = 1.0 - smooth(2.0, 15.0, shore[i]);
            const double damp = 1.0 - smooth(1.0, 7.0, pond[i]);
            const double climate = habitat_noise(p, 83021, 24, seed);
            rocks[i] = stone_at(p, height[i], seed);
            double rock = rocks[i] * (smooth(2.0, 5.0, shore[i]) * (1.0 - damp * .85));
            rock *= 1.0 - smooth(.5, 1.6, crown[i]) * .20;
            const double dry = exposed * std::clamp(.65 + climate * 1.6, .1, 1.0) * (1.0 - damp);
            const double wet = std::max(damp * .88, double(on_mud[i]) * .66);
            const double scrub = std::clamp(dry * .55 + rock * .65 + climate * .2 - crown[i] * .18, 0.0, 1.0);
            Vector2 slope(surface[s + 1] - surface[s - 1], surface[s + stride] - surface[s - stride]);
            slope *= real_t(-.85);
            slope = slope.clamp(Vector2(-.32, -.32), Vector2(.32, .32));
            if (occupied[i]) { rock = 0.0; slope = Vector2(); }
            a[i] = Vector4(rock, dry, wet, leaves[i]);
            b[i] = Vector4(scrub, 0.0, slope.x, slope.y);
            if (const auto *zone = regional_climate(zones, i)) {
                const double cold = zone->x, arid = zone->y, humid = zone->z;
                a[i].x = std::clamp(a[i].x * (1.0 + cold * 1.25) + rocks[i] * cold * .22, 0.0, 1.0);
                a[i].y = std::clamp(a[i].y * (1.0 + arid * 1.2) * (1.0 - cold * .6), 0.0, 1.0);
                a[i].z = std::clamp(a[i].z * (1.0 + humid * .3) * (1.0 - arid * .8), 0.0, 1.0);
                b[i].x = std::clamp(b[i].x + cold * .18 + arid * .12, 0.0, 1.0);
                a[i].w *= 1.0 - cold * .95;
                leaves[i] *= 1.0 - cold * .95;
            }
        }
    }
    Dictionary result;
    result["material"] = material; result["relief"] = relief;
    result["litter"] = litter; result["geology"] = geology;
    return result;
}

Dictionary TerrainKernel::habitat_layout(Vector2i base, int64_t seed, int64_t leaf_volume,
        const Dictionary &fields, const Dictionary &samples, const PackedFloat64Array &trails) {
    const PackedVector4Array climates = fields.get("climate", PackedVector4Array());
    const PackedFloat64Array geology = samples.get("geology", PackedFloat64Array());
    const PackedFloat32Array crowns = fields.get("crowns", PackedFloat32Array());
    const PackedByteArray coast = fields.get("coast", PackedByteArray());
    if (!climates.is_empty() && (climates.size() != climate_count || geology.size() != cells ||
        crowns.size() != cells || coast.size() != cells)) return {};
    const int surveyed = fields.get("surveyed", 0);
    const bool districts_enabled = surveyed != 0 && !climates.is_empty() && fields.has("district_origin");
    const Vector2i geo = fields.get("district_origin", base);
    const int64_t world_seed = fields.get("district_seed", seed);
    const PackedFloat32Array heights = fields.get("heights", PackedFloat32Array());
    if (districts_enabled && heights.size() != cells) return {};
    PackedByteArray districts;
    if (districts_enabled) { districts.resize(cells); districts.fill(0); }
    auto district = districts_enabled ? districts.ptrw() : nullptr;
    const auto zones = climates.is_empty() ? nullptr : climates.ptr();
    const PackedByteArray land = fields.get("land", PackedByteArray()), muddy = fields.get("mud", PackedByteArray()),
        blocked = fields.get("blocked", PackedByteArray()), pools = fields.get("pools", PackedByteArray()),
        objects = fields.get("objects", PackedByteArray());
    const PackedInt32Array tiles = fields.get("tiles", PackedInt32Array()), plants = fields.get("plants", PackedInt32Array());
    const PackedVector4Array material = samples.get("material", PackedVector4Array()), relief = samples.get("relief", PackedVector4Array());
    const PackedFloat64Array litter = samples.get("litter", PackedFloat64Array());
    if (land.size() != cells || muddy.size() != cells || blocked.size() != cells || pools.size() != cells ||
        objects.size() != cells || tiles.size() != cells || plants.size() != cells || material.size() != cells ||
        relief.size() != cells || litter.size() != cells || leaf_volume < 0 || leaf_volume > 3 || trails.size() != cells) return {};
    const auto ground = land.ptr(), on_mud = muddy.ptr(), occupied = blocked.ptr();
    const auto pool = pools.ptr(), shore = coast.ptr(), layers_at = objects.ptr();
    const auto tile = tiles.ptr(), plant = plants.ptr();
    const auto cover = material.ptr(), grade = relief.ptr();
    const auto leaves_at = litter.ptr(), stone = geology.ptr();
    const auto crown = crowns.ptr(), height = heights.ptr();
    auto smooth = [](double from, double to, double value) {
        const double t = std::clamp((value - from) / (to - from), 0.0, 1.0);
        return t * t * (3.0 - 2.0 * t);
    };
    auto index_at = [base](Vector2i p) {
        p -= base;
        return p.x >= 0 && p.y >= 0 && p.x < grid && p.y < grid ? p.y * grid + p.x : -1;
    };
    auto kind = [](Vector4 a, Vector4 b) {
        int selected = Meadow;
        if (a.y > .55) selected = Dry;
        if (b.x > .55) selected = Scrub;
        if (a.w > .20) selected = a.w < .5 ? LightLitter : (a.w < .85 ? Litter : DeepLitter);
        if (a.z > .48) selected = Wet;
        if (a.x > .35) selected = a.x < .85 ? Gravel : Rock;
        if (b.y > .48) selected = Trail;
        return selected;
    };
    PackedByteArray kinds, neighbours, clearance;
    kinds.resize(cells); neighbours.resize(cells); clearance.resize(cells);
    auto selected = kinds.ptrw(), nearby = neighbours.ptrw(), clear = clearance.ptrw();
    const auto trail = trails.ptr();
    std::fill_n(clear, cells, uint8_t(15));
    const bool overview = fields.has("overview");
    // Stamp fixed neighbourhood predicates once. Queries near the captured
    // grid boundary retain their direct checks against the source snapshot.
    for (int y = 0; y < grid; ++y) for (int x = 0; x < grid; ++x) {
        const int i = y * grid + x;
        const bool water_or_void = !ground[i];
        if (water_or_void && !overview) clear[i] &= 1;
        const bool obstruction = layers_at[i] != 0 || plant[i] == tree;
        const bool ruins = layers_at[i] & ((1 << int(ew::Layer::FLOOR)) | (1 << int(ew::Layer::WALL)));
        const bool path = layers_at[i] & (1 << int(ew::Layer::PATH));
        if (overview && !path) continue;
        if (!obstruction && !ruins && !path && (!water_or_void || !shoreline(ground, i))) continue;
        for (int dy = -5; dy <= 5; ++dy) for (int dx = -5; dx <= 5; ++dx) {
            const int nx = x + dx, ny = y + dy, squared = dx * dx + dy * dy;
            if (nx < 0 || ny < 0 || nx >= grid || ny >= grid) continue;
            const int target = ny * grid + nx;
            if (ruins && squared <= 25) nearby[target] |= 1;
            if (path && squared <= 9) nearby[target] |= 2;
            if (obstruction && std::abs(dx) <= 1 && std::abs(dy) <= 1) clear[target] &= ~uint8_t(1);
            if (water_or_void) {
                if (squared <= 1) clear[target] &= ~uint8_t(2);
                if (squared <= 9) clear[target] &= ~uint8_t(4);
                if (squared <= 16) clear[target] &= ~uint8_t(8);
            }
        }
    }
    // Bare silt follows the low, thinly vegetated part of a surveyed bank.
    // A pair must share an edge and touch fresh water. This keeps diagonal
    // stretches grassy where individual flecks would form a dotted line.
    auto exposed = [&](int i, Vector2i p) {
        return i >= 0 && on_mud[i] && pool[i] <= 2 && !occupied[i] && trail[i] <= .48 &&
               !litter_layer(leaves_at[i]) && growth_at(p, seed) + std::min(.075, height[i] * .02) < -.025;
    };
    auto shelf = [&](int i, Vector2i p) {
        if (!exposed(i, p)) return false;
        for (Vector2i q : {p + Vector2i(1, 0), p - Vector2i(1, 0), p + Vector2i(0, 1), p - Vector2i(0, 1)}) {
            const int j = index_at(q);
            if (exposed(j, q) && (pool[i] == 1 || pool[j] == 1)) return true;
        }
        return false;
    };
    // Each eight-cell soil patch fits wholly inside its owning chunk.
    const int inset = overview ? grid / 3 : 0;
    const Vector2i last = base + Vector2i(grid - 1 - inset, grid - 1 - inset);
    for (int by = floor_div(base.y + inset, 8); by <= floor_div(last.y, 8); ++by) {
        for (int bx = floor_div(base.x + inset, 8); bx <= floor_div(last.x, 8); ++bx) {
            const Vector2i block(bx, by), first = block * 8;
            const int64_t key = ew::coordinate_hash(bx, by, seed + 31711);
            const Vector2i size(1 + int(key % 5 == 0), 1 + int((key >> 5) % 7 == 0));
            Vector2i position = first + Vector2i(1 + (key >> 10) % (7 - size.x), 1 + (key >> 16) % (7 - size.y));
            const Rect2i soil_accent(position, size);
            const Vector2i center = position + size / 2;
            int i = index_at(center);
            int patch = i < 0 ? Meadow : kind(cover[i], grade[i]);
            double wet = .48, leaves = .22, scrub = .55;
            Vector2i wet_point = center;
            for (int y : {2, 5}) for (int x : {2, 5}) {
                const Vector2i p = first + Vector2i(x, y);
                i = index_at(p);
                if (i < 0 || !ground[i] || on_mud[i]) continue;
                const double damp = (1.0 - smooth(1.0, 7.0, pool[i])) * .88;
                if (damp > wet) { wet = damp; wet_point = p; }
            }
            if (wet > .48) {
                patch = Wet;
                position = (wet_point - size / 2).clamp(first + Vector2i(1, 1), first + Vector2i(7, 7) - size);
            }
            for (int dy = -1; dy <= 1; ++dy) for (int dx = -1; dx <= 1; ++dx) {
                i = index_at(center + Vector2i(dx, dy));
                if (i < 0 || !ground[i]) continue;
                if (cover[i].z > wet && !on_mud[i]) { wet = cover[i].z; patch = Wet; }
                else if (wet <= .48 && patch != Dry && cover[i].w > leaves) { leaves = cover[i].w; patch = Litter; }
                else if (wet <= .48 && leaves <= .22 && patch != Rock && grade[i].x > scrub) { scrub = grade[i].x; patch = Scrub; }
            }
            if (patch != Wet && patch != Dry && ((key >> 22) & 255) > 150) patch = Meadow;
            for (int y = 0; y < 8; ++y) for (int x = 0; x < 8; ++x) {
                const Vector2i p = first + Vector2i(x, y);
                i = index_at(p);
                if (i < 0 || !ground[i]) continue;
                int value = Rect2i(position, size).has_point(p) ? patch : Meadow;
                const auto *zone = regional_climate(zones, i);
                const int leaf_kind = litter_layer(leaves_at[i]);
                if (leaf_kind && value != Rock && value != Trail) value = leaf_kind;
                if (value == Litter && !leaf_volume) value = Meadow;
                const bool mapped = district && (surveyed & (1 << sample_index(i)));
                // A soil patch is mostly vegetated wet ground. Bare earth is
                // tied to freshwater banks or a rare one/two-cell scuff; leaf
                // cover still follows the actual crowns. No world tile changes.
                if (on_mud[i] && !occupied[i]) {
                    value = leaf_kind ? leaf_kind : Wet;
                    const bool bare = mapped && pool[i] <= 2 ? shelf(i, p) :
                        pool[i] <= 1 || (!zone && key % 5 == 0 && soil_accent.has_point(p));
                    if (!leaf_kind && bare) value = DampSoil;
                }
                if (occupied[i]) value = Meadow;
                if (trail[i] > .48) value = Trail;
                if (zone && !occupied[i] && value == Trail && !(nearby[i] & 2)) value = leaf_kind;
                double growth = 0;
                if ((mapped || zone) && !occupied[i] && value != Trail && !on_mud[i]) {
                    // A small diagonal field breaks the long contour into swales.
                    growth = growth_at(p, seed);
                    if (zone) {
                        // Dry woodland has open crowns. Grass and fallen leaves
                        // collect on the sheltered side of the same outcrops
                        // as the shrubs. Keep the measured litter for placement.
                        if (zone->w == Subtropical && leaf_kind && value == leaf_kind)
                            value = litter_layer(leaves_at[i] * .52 + growth * .92 - stone[i] * .12);
                        value = regional_cover(value, zone->w, stone[i], crown[i], shore[i] >= 3 && pool[i] >= 3, growth);
                        // Exposed grass fades in short runs on the windward lip.
                        // The same fertility field carries inland into scrub.
                        if (value == Meadow && tile[i] == int(ew::Tile::LAND) && shore[i] <= 5 && pool[i] > 5) {
                            const double salt = cover[i].y * .38 - growth + habitat_noise(p, 47387, 6, seed) * .55;
                            if (salt > .11 + shore[i] * .085) value = Dry;
                        }
                    }
                }
                if (mapped) {
                    const auto place = ew::districts::landscape_at(geo + p - base, world_seed, height[i], shore[i], pool[i]);
                    district[i] = place.district;
                    if (!occupied[i] && !on_mud[i] && value != Trail && tile[i] == int(ew::Tile::LAND)) {
                        value = district_cover(place, value, float(stone[i]), crown[i], float(leaves_at[i]),
                                               zone && zone->w >= Cold, float(growth));
                    }
                }
                selected[i] = value;
            }
        }
    }
    Dictionary result;
    result["kinds"] = kinds; result["districts"] = districts;
    result["neighbours"] = neighbours; result["clearance"] = clearance;
    return result;
}

PackedInt32Array TerrainKernel::habitat_sites(Vector2i base, int64_t salt, int64_t halo, int64_t nest_period,
        const PackedInt32Array &tiles, const PackedInt32Array &plants,
        const PackedByteArray &kinds, const PackedByteArray &coast, const PackedByteArray &pools,
        const PackedByteArray &banks, const PackedByteArray &bodies) {
    constexpr int chunk = grid / 3;
    if (halo < 0 || halo > chunk || nest_period <= 0 ||
        tiles.size() != cells || plants.size() != cells || kinds.size() != cells || coast.size() != cells ||
        pools.size() != cells || banks.size() != cells || bodies.size() != cells) return {};

    // Keep row order across the halo. Test the final ground material because
    // coastal rock and beacon aprons can add stone after habitat_layout.
    const int edge = chunk - int(halo);
    PackedInt32Array sites;
    sites.resize(2 * (grid - 2 * edge) * (grid - 2 * edge));
    auto out = sites.ptrw();
    int cursor = 0;
    for (int y = edge; y < grid - edge; ++y) {
        for (int x = edge; x < grid - edge; ++x) {
            const int i = y * grid + x;
            const int key = ew::coordinate_hash(int64_t(base.x) + x, int64_t(base.y) + y, salt);
            if (plants[i] != tree) {
                if (tiles[i] == water) {
                    if (!banks[i] && !bodies[i]) continue;
                } else if (tiles[i] == int(ew::Tile::LAND) && coast[i] > 5 && pools[i] > 3 &&
                           kinds[i] != Rock && kinds[i] != Gravel && kinds[i] != Shale && key % nest_period != 0) continue;
            }
            out[cursor++] = i;
            out[cursor++] = key;
        }
    }
    sites.resize(cursor);
    return sites;
}

// A chart texel covers 4x4 cells. Fold the exact walk pigments and normals
// into the same arrays that receive roofs, paths and canopy cover. Sand and
// deep water chunks don't need a habitat survey.
PackedColorArray TerrainKernel::overview_ground(const PackedInt32Array &terrain, const PackedByteArray &kinds,
        const PackedVector4Array &relief, const PackedColorArray &palette, double ground_scale) {
    constexpr int chunk = grid / 3, stride = 4, samples = chunk / stride, plane = samples * samples;
    if (terrain.size() != chunk * chunk || ground_scale <= 0.0) return {};
    const bool surveyed = kinds.size() == cells && relief.size() == cells && !palette.is_empty();
    PackedColorArray result;
    static_assert(plane == ew::chart::bins);
    result.resize(ew::chart::palette + palette.size());
    auto out = result.ptrw();
    std::fill_n(out, ew::chart::palette, Color(0, 0, 0, 0));
    for (int kind = 0; kind < palette.size(); ++kind) {
        Color ink = palette[kind];
        ink.a = ew::districts::season_weight(kind);
        out[ew::chart::palette + kind] = ink;
    }
    constexpr float weight = 1.f / (stride * stride);
    for (int y = 0; y < chunk; ++y) for (int x = 0; x < chunk; ++x) {
        const auto tile = terrain[y * chunk + x];
        const int index = (y / stride) * samples + x / stride;
        if (tile == int(ew::Tile::SAND)) {
            ew::chart::index(out, y * chunk + x) = ew::chart::sand;
            out[index].b += weight;
            out[index].a += weight;
            continue;
        }
        if (tile != int(ew::Tile::LAND) && tile != mud) continue;
        const int i = (y + chunk) * grid + x + chunk;
        if (!surveyed || kinds[i] >= palette.size()) return {};
        out[index].a += weight;
        ew::chart::index(out, y * chunk + x) = kinds[i] + 1;
        if (tile == mud) out[index].g += weight;
        out[index + 2 * plane] += palette[kinds[i]] * weight;
        const auto &v = relief[i];
        const Vector3 n = Vector3(v.z, 1.0, v.w / ground_scale).normalized();
        out[index + 3 * plane] += Color(n.x * .5 + .5, n.y * .5 + .5, n.z * .5 + .5,
                                        ew::districts::season_weight(kinds[i])) * weight;
    }
    return result;
}

PackedByteArray TerrainKernel::habitat_texture(Vector2i origin, const PackedByteArray &kinds,
        const PackedVector2Array &slopes, const Array &coverage, bool compact) {
    if (kinds.size() != kind_side * kind_side || slopes.size() != field * field || coverage.size() != 16) return {};
    std::array<std::vector<PackedByteArray>, 16> masks;
    for (int i = 0; i < 16; ++i) {
        const Array options = coverage[i];
        if (options.is_empty()) return {};
        for (const Variant &value : options) {
            const PackedByteArray pixels = value;
            if (pixels.size() != tile_area) return {};
            masks[i].push_back(pixels);
        }
    }
    PackedByteArray result;
    // Without a roof the three shelter channels would all be empty. Store
    // four adjacent material codes in each RGBA texel instead. The last
    // rows always carry full RGBA slope, pooling and light data.
    const int channels = compact ? 1 : 4;
    const int row_bytes = side * channels;
    result.resize(row_bytes * (side + field));
    auto out = result.ptrw();
    // In the full layout, every native texel starts with G/B/A unsheltered.
    if (!compact) std::fill_n(out, row_bytes * side, uint8_t{0});
    std::fill_n(out + row_bytes * side, row_bytes * field, uint8_t{0});
    for (int y = 0; y < field; ++y) for (int x = 0; x < field; ++x) {
        const Vector2 slope = slopes[y * field + x];
        const int offset = (side + y) * row_bytes + x * 4;
        out[offset] = uint8_t(std::round((double(slope.x) * .5 + .5) * 255.0));
        out[offset + 1] = uint8_t(std::round((double(slope.y) * .5 + .5) * 255.0));
    }
    for (int y = 0; y < kind_side - 1; ++y) for (int x = 0; x < kind_side - 1; ++x) {
        const int index = y * kind_side + x;
        const std::array<int, 4> materials{kinds[index], kinds[index + 1], kinds[index + kind_side], kinds[index + kind_side + 1]};
        const int variant = ew::coordinate_hash(int64_t(origin.x) + x - 3, int64_t(origin.y) + y - 3, 1);
        const int backing = std::find(materials.begin(), materials.end(), 0) == materials.end() ? materials[0] : 0;
        std::array<uint8_t, tile_area> tile;
        tile.fill(backing);
        const bool plain = materials[0] == materials[1] && materials[1] == materials[2] && materials[2] == materials[3];
        if (!plain) for (int material : layers) {
            int corners = 0;
            for (int bit = 0; bit < 4; ++bit) if (materials[bit] == material) corners |= 1 << bit;
            if (!corners) continue;
            const auto &mask = masks[corners][variant % masks[corners].size()];
            for (int i = 0; i < tile_area; ++i) if (mask[i]) tile[i] = material;
        }
        if (!plain) without_flecks(tile);
        else weathering(tile, backing, variant);
        for (int dy = 0; dy < cell_pixels; ++dy) for (int dx = 0; dx < cell_pixels; ++dx) {
            const int px = x * cell_pixels - cell_pixels / 2 + dx, py = y * cell_pixels - cell_pixels / 2 + dy;
            if (px >= 0 && py >= 0 && px < side && py < side) out[(py * side + px) * channels] = tile[dy * cell_pixels + dx];
        }
    }
    return result;
}

// Keep rainfall exact at the native texel. Falling snow spreads in a wider
// cone. Two nested footprints give it a dense core and a thin windblown rim.
// The longest reach, including the edge normal, fits inside one spare cell.
PackedByteArray TerrainKernel::roof_shelter(PackedByteArray pixels, const Array &boxes) {
    if (pixels.size() != side * (side + field) * 4 || boxes.is_empty()) return pixels;
    const Rect2i tile(0, 0, side, side);
    Rect2i bounds;
    uint8_t *out = pixels.ptrw();
    for (const Variant &value : boxes) {
        const Dictionary entry = value;
        const Rect2i box = Rect2i(entry["rect"]).intersection(tile);
        const uint8_t snow = entry["snow"];
        if (!box.has_area()) continue;
        bounds = bounds.has_area() ? bounds.merge(box) : box;
        for (int y = box.position.y; y < box.get_end().y; ++y)
            for (int x = box.position.x; x < box.get_end().x; ++x) {
                const int index = (y * side + x) * 4;
                out[index + 1] = 255;
                out[index + 2] = std::max(out[index + 2], snow);
            }
    }
    if (!bounds.has_area()) return pixels;

    // Count actual shelter once, including overlapping panels and rafters.
    const int w = bounds.size.x, h = bounds.size.y, stride = w + 1;
    const int base = (bounds.position.y * side + bounds.position.x) * 4;
    std::vector<int> sum(stride * (h + 1));
    for (int y = 0; y < h; ++y) {
        int row = 0;
        for (int x = 0; x < w; ++x) {
            row += out[base + (y * side + x) * 4 + 2];
            sum[(y + 1) * stride + x + 1] = sum[y * stride + x + 1] + row;
        }
    }
    constexpr int wide = cell_pixels - 2, core = cell_pixels / 2 - 1;
    const auto covered = [&](int x, int y, int r) {
        const int a = std::clamp(x - r, 0, w), b = std::clamp(x + r + 1, 0, w);
        const int c = std::clamp(y - r, 0, h) * stride, d = std::clamp(y + r + 1, 0, h) * stride;
        const int span = 2 * r + 1;
        return double(sum[d + b] - sum[d + a] - sum[c + b] + sum[c + a]) / (span * span);
    };
    const Rect2i area = bounds.grow(wide).intersection(tile);
    for (int y = area.position.y; y < area.get_end().y; ++y) {
        for (int x = area.position.x; x < area.get_end().x; ++x) {
            const int u = x - bounds.position.x, v = y - bounds.position.y;
            const double mask = covered(u, v, core) * 0.33 + covered(u, v, wide) * 0.67;
            out[(y * side + x) * 4 + 2] = uint8_t(mask + 0.5);
        }
    }
    for (int y = area.position.y; y < area.get_end().y; ++y) {
        for (int x = area.position.x; x < area.get_end().x; ++x) {
            const int at = (y * side + x) * 4 + 2;
            if (out[at] == 0 || out[at] == 255) continue;
            const int dx = out[x ? at - 4 : at] - out[x + 1 < side ? at + 4 : at];
            const int dy = out[y ? at - 4 * side : at] - out[y + 1 < side ? at + 4 * side : at];
            if (dx || dy) out[at + 1] = 1 + (int(std::round(std::atan2(dy, dx) * (4.0 / Math_PI))) + 8) % 8;
        }
    }
    return pixels;
}

// Neighbours are in north, west, east, south order. A ray continues in
// its incident direction or scatters. Closed faces return some of the
// light to the room. An open edge loses that energy to the exterior.
// Accumulate the lamp and hearth bands in a fixed order for shared seams.
PackedVector2Array TerrainKernel::room_bounce(const PackedInt32Array &links, const PackedVector2Array &sources,
                                               const PackedByteArray &covered, int64_t steps, int64_t outside) {
    const int64_t count = links.size() / 4;
    if (count * 4 != links.size() || covered.size() != count || sources.size() > count || steps < 0 || steps > 64 || outside >= 0) return {};
    const uint8_t *ceiling = covered.ptr();
    const int32_t *next = links.ptr();
    for (int64_t i = 0; i < links.size(); ++i)
        if (next[i] >= count) return {};

    struct Cell {
        std::array<Vector2, 4> ray;
        Vector2 diffuse;
    };
    std::vector<Cell> current(count), arriving(count);
    PackedVector2Array result;
    result.resize(count);
    Vector2 *total = result.ptrw();
    for (int64_t i = 0; i < count; ++i) {
        total[i] = i < sources.size() ? sources[i] : Vector2();
        current[i].ray.fill(total[i]);
        current[i].diffuse = total[i];
    }
    for (int64_t pass = 0; pass < steps; ++pass) {
        for (int64_t i = 0; i < count; ++i) {
            Cell &cell = arriving[i];
            Vector2 sum;
            for (int k = 0; k < 4; ++k) {
                const int32_t j = next[i * 4 + k];
                if (j == outside) {
                    cell.ray[k] = Vector2();
                    continue;
                }
                cell.ray[k] = j < 0 ? current[i].ray[3 - k] * 0.24f + current[i].diffuse * 0.53f
                                    : current[j].ray[k] * 0.50f + current[j].diffuse * 0.45f;
                sum += cell.ray[k];
            }
            // A gap above the cell loses part of the scattered energy to the sky.
            // Light travelling straight under the opening keeps its direction.
            cell.diffuse = sum * (ceiling[i] ? 0.25f : 0.15f);
            total[i] += cell.diffuse;
        }
        current.swap(arriving);
    }
    return result;
}
