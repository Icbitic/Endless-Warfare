#include "extension.hpp"
#include "content_rules.hpp"
#include "coordinate_hash.hpp"
#include "woodland.hpp"
#include "island_districts.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <vector>

using namespace godot;

namespace {
constexpr int chunk_size = 32;
constexpr int setback = 4;

uint32_t cell_hash(uint32_t cell, uint32_t seed) {
    // Same bounded integer mix used for tree priority and mortality.
    uint32_t value = cell ^ seed;
    value = ((value >> 16) ^ value) * 0x45d9f3bU;
    value = ((value >> 16) ^ value) * 0x45d9f3bU;
    return ((value >> 16) ^ value) & 0xffffffU;
}

double roll_for(uint32_t cell, uint32_t seed) {
    return cell_hash(cell, seed) / 16777216.0;
}

Vector2 weights(bool mud, double moisture, int coast, int water) {
    using namespace ew::woodland;
    const double coastal = 1.0 - smooth(1, 9, coast);
    const double firmness = smooth(.5, 6, water);
    if (mud) {
        const double saturated = smooth(.22, .65, moisture);
        const double trees = mix(.10, .42, firmness) * mix(1, .35, saturated) * (1 - coastal * .94);
        const double bushes = mix(.25, .95, firmness) * mix(1, .45, saturated) * (1 - coastal * .85);
        return Vector2(water <= 1 ? 0.0 : trees, bushes);
    }
    const double damp = smooth(-.25, .3, moisture);
    return Vector2(mix(.65, 1.12, damp) * mix(.4, 1, firmness) * (1 - coastal * .85),
                   mix(.65, 1.25, damp) * (1 - coastal * .6));
}

// Only the narrow band between cardinal and radial clearance needs the
// full circular test. No crown spacing is reserved by a rejected proposal.
bool clear_of_water(int x, int y, int side, const uint8_t *land, int distance) {
    if (distance < setback) return false;
    if (distance >= 6) return true;
    if (x < setback || y < setback || x >= side - setback || y >= side - setback) return false;
    for (int dy = -setback; dy <= setback; ++dy)
        for (int dx = -setback; dx <= setback; ++dx)
            if (dx * dx + dy * dy <= setback * setback && !land[(y + dy) * side + x + dx])
                return false;
    return true;
}
} // namespace

Dictionary TerrainKernel::vegetation_proposals(const Dictionary &source, const Array &noise,
                                                const Array &chunks, const PackedByteArray &supports) {
    const int side = source.get("size", 0);
    if (side < 1 || side > 4096 || noise.size() != 5) return {};
    const int count = side * side, across = (side + chunk_size - 1) / chunk_size;
    const PackedByteArray land = source["land"], occupied = source["occupied"],
                          coast = source["coast"], water = source["water"];
    const PackedFloat64Array moisture = source["moisture"];
    if (land.size() != count || occupied.size() != count || coast.size() != count || water.size() != count ||
        moisture.size() != count || chunks.size() != across * across) return {};
    std::array<Ref<FastNoiseLite>, 5> fields;
    for (int i = 0; i < 5; ++i) {
        fields[i] = noise[i];
        if (fields[i].is_null()) return {};
    }
    const ew::woodland::Stand woodland(source, fields.data());
    std::vector<PackedInt32Array> terrain(chunks.size());
    std::vector<const int32_t *> tiles(chunks.size());
    for (int i = 0; i < chunks.size(); ++i) {
        terrain[i] = chunks[i];
        if (terrain[i].is_empty()) continue;
        if (terrain[i].size() != chunk_size * chunk_size) return {};
        tiles[i] = terrain[i].ptr();
    }
    const Vector2i center = source["center"];
    const int64_t clearing = source["clearing"], seed = source["seed"];
    const double density = source["tree_density"], shrubs = source["bush_density"], limit = source["limit"];
    const bool warm = source["warm"];
    const auto *dry = land.ptr(), *taken = occupied.ptr(), *beach = coast.ptr(), *bank = water.ptr();
    const auto *wet = moisture.ptr();
    const auto *allowed = supports.ptr();
    const int tile_count = supports.size();
    PackedInt32Array cells, ordinary, sheltered, conditional;
    PackedByteArray mature;
    const PackedInt32Array bands = source["crown_bands"];
    const Vector2i origin = source["origin"];
    const int period = source["period"];
    const int64_t species_seed = source["species_seed"];
    if (warm && (bands.size() != side * 3 || period <= 0)) return {};
    const PackedFloat32Array heights = source.get("district_heights", PackedFloat32Array());
    const PackedByteArray pools = source.get("district_pools", PackedByteArray());
    const int64_t world_seed = source.get("district_seed", 0);
    if (!heights.is_empty() && (heights.size() != count || pools.size() != count)) return {};
    const auto *rows = bands.ptr();
    if (clearing < 0 || clearing > 8192) return {};
    for (int y = 1; y < side - 1; ++y) {
        const int row = y / chunk_size * across, local = y % chunk_size * chunk_size;
        for (int x = 1; x < side - 1; ++x) {
            int cell = y * side + x;
            if (!dry[cell] || taken[cell]) continue;
            const int64_t dx = int64_t(x) - center.x, dy = int64_t(y) - center.y;
            if (dx * dx + dy * dy <= clearing * clearing) continue;
            const double roll = roll_for(cell, seed);
            if (roll >= limit) continue;
            const auto *chunk = tiles[row + x / chunk_size];
            const int tile = chunk ? chunk[local + x % chunk_size] : int(ew::Tile::WATER);
            const bool sand = tile == int(ew::Tile::SAND), mud = tile == int(ew::Tile::MUD);
            if (tile < 0 || tile >= tile_count || !allowed[tile] || (sand && beach[cell] <= 2)) continue;
            const Vector2 weight = weights(mud, wet[cell], beach[cell], bank[cell]);
            // Only muddy coastal sites can host mangroves. The climate and
            // marine rules stay in WorldClimate, so they are shared with art.
            const bool coastal = warm && mud && bank[cell] <= 3;
            const bool open = clear_of_water(x, y, side, dry, bank[cell]);
            double tree = 0;
            if (open || coastal) {
                double cover = woodland.density(Vector2(x, y), weight.x);
                if (!heights.is_empty()) {
                    // Soil counts from the first bank cell. The renderer counts from water.
                    const auto place = ew::districts::landscape_at(origin + Vector2i(x,y), world_seed,
                                                                  heights[cell], beach[cell] + 1, pools[cell] + 1);
                    const double gap = fields[2]->get_noise_2d(x, y);
                    cover = ew::districts::stand_cover(place, cover, woodland.regional ? woodland.gain : 1.0, gap);
                    cover *= ew::districts::clearing_edge(Vector2(dx,dy), int(clearing), gap);
                }
                tree = density * cover * weight.x;
                if (sand) tree *= .03;
            }
            const double ordinary_tree = open ? tree : 0.0;
            const double sheltered_tree = coastal ? std::max(tree, density * .65) : ordinary_tree;
            double bush = 0;
            if (shrubs > 0 && roll >= ordinary_tree) {
                const double cover = std::clamp((fields[0]->get_noise_2d(x, y) + .15) * 1.7, 0.0, 1.0);
                const bool shore = x == 1 || y == 1 || x == side - 2 || y == side - 2 ||
                                   !dry[cell - 2] || !dry[cell + 2] || !dry[cell - 2 * side] || !dry[cell + 2 * side];
                bush = shrubs * (.35 + cover + (shore ? .5 : 0)) * weight.y;
                if (sand) bush *= .05;
            }
            if (roll >= sheltered_tree + bush) continue;
            auto choose = [&](double chance) {
                if (roll < chance) return int(ew::Tile::TREE);
                return roll < chance + bush ? int(ew::Tile::BUSH) : -1;
            };
            const int normal = choose(ordinary_tree), marine = choose(sheltered_tree);
            if (warm) {
                // Each row supplies an exact interval in the same 31-bit
                // species draw used by the renderer. Only sheltered sites and
                // moisture-sensitive crowns need a local climate lookup.
                const auto *band = rows + y * 3;
                bool large = false;
                if (normal == int(ew::Tile::TREE) && band[0] != band[1]) {
                    const int64_t u = int64_t(origin.x) + x + period / 2;
                    const int64_t longitude = (u % period + period) % period - period / 2;
                    const int draw = ew::coordinate_hash(longitude, int64_t(origin.y) + y, species_seed);
                    large = draw >= band[0] && draw < band[1];
                }
                if (normal != marine || (large && band[2])) conditional.push_back(cells.size());
                mature.push_back(large);
            }
            cells.push_back(cell);
            ordinary.push_back(normal);
            sheltered.push_back(marine);
        }
    }
    Dictionary result;
    result["cells"] = cells;
    result["ordinary"] = ordinary;
    result["sheltered"] = sheltered;
    result["mature"] = mature;
    result["conditional"] = conditional;
    return result;
}

namespace {
// A padded stencil keeps the innermost spacing loop to one store per offset.
// Empty slots for pre-existing trees come from the same occupancy map used by
// the proposal pass. Bushes block only their own cells.
std::vector<int> spacing(double radius, int stride) {
    std::vector<int> offsets;
    const int extent = int(std::ceil(radius));
    for (int y = -extent; y <= extent; ++y)
        for (int x = -extent; x <= extent; ++x)
            if (x*x + y*y < radius*radius) offsets.push_back(y * stride + x);
    return offsets;
}
} // namespace

Dictionary TerrainKernel::plant_woodland(const Dictionary &source, const PackedInt32Array &cells,
                                         const PackedInt32Array &tiles, const PackedByteArray &mature) {
    const int side = source.get("size", 0);
    const bool warm = source.get("warm", false);
    const PackedByteArray occupied = source["occupied"];
    const PackedFloat64Array moisture = source["moisture"];
    const double root = source["root_spacing"], crown = source["crown_spacing"], gap = source["emergent_spacing"];
    if (side < 1 || side > 4096 || occupied.size() != side * side || moisture.size() != side * side ||
        cells.size() != tiles.size() || (warm && mature.size() != cells.size()) ||
        !(root >= 0 && root <= 64 && crown >= 0 && crown <= 64 && gap >= 0 && gap <= 64)) return {};
    const int pad = int(std::ceil(warm ? std::max({root, crown, gap}) : root)), stride = side + 2 * pad;
    const auto roots = spacing(root, stride), crowns = spacing(crown, stride), gaps = spacing(gap, stride);
    std::vector<uint8_t> blocked(stride * stride), tall(warm ? stride * stride : 0);
    auto index = [&](int cell) { return (cell / side + pad) * stride + cell % side + pad; };
    auto reserve = [&](int at, bool large) {
        for (int d : large ? crowns : roots) blocked[at + d] = 1;
        if (warm)
            for (int d : large ? gaps : crowns) tall[at + d] = 1;
    };
    const auto *taken = occupied.ptr();
    for (int i = 0; i < side * side; ++i)
        if (taken[i] == 2) reserve(index(i), false);

    const int across = (side + chunk_size - 1) / chunk_size;
    std::vector<Dictionary> by_chunk(across * across);
    auto plant = [&](int cell, ew::Tile tile) {
        const int x = cell % side, y = cell / side;
        auto &chunk = by_chunk[y / chunk_size * across + x / chunk_size];
        chunk[Vector3i(x % chunk_size, y % chunk_size, int(ew::Layer::PLANT))] = int(tile);
    };
    // Preserve row order for bushes and the exact (priority, root) order
    // for trees, including the rare 24-bit priority tie.
    const uint32_t seed = int64_t(source["seed"]);
    const double mortality = source["dead_tree_ratio"];
    const auto *sites = cells.ptr(), *kinds = tiles.ptr();
    const auto *large = mature.ptr();
    const auto *wet = moisture.ptr();
    int trees = 0, dead = 0, bushes = 0;
    struct Candidate { uint32_t priority; int site; bool mature; };
    std::vector<Candidate> candidates;
    candidates.reserve(cells.size());
    for (int i = 0; i < cells.size(); ++i) {
        const int cell = sites[i];
        if (cell < 0 || cell >= side * side || taken[cell]) return {};
        if (kinds[i] == int(ew::Tile::BUSH)) {
            plant(cell, ew::Tile::BUSH);
            ++bushes;
        } else if (kinds[i] == int(ew::Tile::TREE)) {
            candidates.push_back({cell_hash(cell, seed + 2), cell, warm && large[i] != 0});
        }
    }
    std::sort(candidates.begin(), candidates.end(), [](Candidate a, Candidate b) {
        return a.priority == b.priority ? a.site < b.site : a.priority < b.priority;
    });
    for (auto candidate : candidates) {
        const int cell = candidate.site, at = index(cell);
        if (blocked[at]) continue;
        const bool snag = roll_for(cell, seed + 1) < mortality + std::max(0.0, -wet[cell] - .1) * .65;
        const bool emergent = !snag && candidate.mature;
        if (emergent && tall[at]) continue;
        plant(cell, snag ? ew::Tile::DEAD_TREE : ew::Tile::TREE);
        reserve(at, emergent);
        if (snag) ++dead;
        else ++trees;
    }
    Dictionary chunks, result;
    for (int i = 0; i < across * across; ++i)
        if (!by_chunk[i].is_empty()) chunks[Vector2i(i % across, i / across)] = by_chunk[i];
    result["chunks"] = chunks;
    result["trees"] = trees;
    result["dead_trees"] = dead;
    result["bushes"] = bushes;
    return result;
}
