#include "extension.hpp"
#include <algorithm>
#include <array>
#include <godot_cpp/classes/fast_noise_lite.hpp>

using namespace godot;
namespace {
constexpr int water_reach = 10, coast_reach = 12;

double bank(double distance, double reach) {
    const double t = std::clamp(distance / reach, 0.0, 1.0);
    return 1.0 - t * t * (3.0 - 2.0 * t);
}

// A recessed bay retains moisture. Land blocks the view of open sea and
// freshwater never counts as exposure. Sample exactly the original 8 rays.
double shelter(int x, int y, int side, const uint8_t *land, const uint8_t *ocean) {
    int exposed = 0;
    for (int dy = -1; dy <= 1; ++dy)
        for (int dx = -1; dx <= 1; ++dx) {
            if (dx == 0 && dy == 0) continue;
            static constexpr int axis[] = {6, 12, 20}, diagonal[] = {4, 8, 14};
            for (int step : (dx && dy ? diagonal : axis)) {
                int px = x + dx * step, py = y + dy * step;
                if (px < 0 || py < 0 || px >= side || py >= side) {
                    ++exposed;
                    continue;
                }
                int index = py * side + px;
                if (land[index]) break;
                exposed += ocean[index];
            }
        }
    return std::clamp((.375 - exposed / 24.0) / .25, 0.0, 1.0);
}
} // namespace

Dictionary TerrainKernel::overview_shores(Vector2i size, const PackedByteArray &land,
                                          const PackedByteArray &ocean) {
    const int64_t count = int64_t(size.x) * size.y;
    if (size.x < 3 || size.y < 3 || count > 16777216 || land.size() != count || ocean.size() != count)
        return {};
    const int32_t offsets[] = {-1, 1, -size.x, size.x};
    std::array<PackedByteArray, 2> distances;
    std::array<std::vector<int32_t>, 2> queues;
    for (auto &d : distances) {
        d.resize(count);
        d.fill(255);
    }
    const auto *ground = land.ptr();
    const auto *sea = ocean.ptr();
    auto *coast = distances[0].ptrw();
    auto *pools = distances[1].ptrw();
    for (int32_t y = 1; y < size.y - 1; ++y)
        for (int32_t x = 1; x < size.x - 1; ++x) {
            int32_t cell = y * size.x + x;
            if (!ground[cell])
                continue;
            bool coastal = false, freshwater = false;
            for (auto offset : offsets)
                if (!ground[cell + offset]) {
                    coastal |= sea[cell + offset] != 0;
                    freshwater |= sea[cell + offset] == 0;
                }
            if (coastal) {
                coast[cell] = 0;
                queues[0].push_back(cell);
            }
            if (freshwater) {
                pools[cell] = 0;
                queues[1].push_back(cell);
            }
        }
    // Maps and simulated islands share these two land-only floods.
    for (int c = 0; c < 2; ++c) {
        auto *d = distances[c].ptrw();
        for (size_t head = 0; head < queues[c].size(); ++head) {
            int32_t cell = queues[c][head];
            if (d[cell] >= (c == 0 ? coast_reach : water_reach))
                continue;
            for (auto offset : offsets) {
                int32_t next = cell + offset;
                if (next >= 0 && next < count && ground[next] && d[next] == 255) {
                    d[next] = d[cell] + 1;
                    queues[c].push_back(next);
                }
            }
        }
    }
    Dictionary result;
    result["coast_distance"] = distances[0];
    result["pool_distance"] = distances[1];
    return result;
}

Dictionary TerrainKernel::soil_fields(int64_t side, const PackedByteArray &land, const PackedByteArray &ocean,
                                      const PackedInt32Array &ids, const PackedFloat32Array &reaches, const Array &noise) {
    if (side < 3 || side > 4096 || (!ids.is_empty() && ids.size() != side * side) || noise.size() != 2)
        return {};
    Ref<FastNoiseLite> patches = noise[0], detail = noise[1];
    if (patches.is_null() || detail.is_null()) return {};
    Dictionary result = overview_shores(Vector2i(side, side), land, ocean);
    if (result.is_empty()) return {};
    const PackedByteArray coast_distance = result["coast_distance"], pool_distance = result["pool_distance"];
    PackedByteArray water_distance;
    PackedFloat64Array moisture, cover;
    water_distance.resize(land.size());
    moisture.resize(land.size());
    cover.resize(land.size());
    const auto *ground = land.ptr(), *sea = ocean.ptr();
    const auto *coast = coast_distance.ptr(), *pools = pool_distance.ptr();
    const auto *islands = ids.is_empty() ? nullptr : ids.ptr();
    const auto *reach = reaches.ptr();
    const int island_count = reaches.size();
    auto *water = water_distance.ptrw();
    auto *wet = moisture.ptrw(), *sheltered = cover.ptrw();
    for (int y = 0; y < side; ++y)
        for (int x = 0; x < side; ++x) {
            const int i = y * side + x;
            const int nearest = std::min(coast[i], pools[i]);
            water[i] = nearest <= water_reach ? nearest : 255;
            wet[i] = sheltered[i] = 0;
            if (!ground[i]) continue;
            const int id = islands ? islands[i] : -1;
            if (id >= island_count) return {};
            double pool = bank(pools[i], id >= 0 ? reach[id] : 8.0);
            double shore = bank(coast[i], 6.0);
            if (shore > 0) sheltered[i] = shelter(x, y, side, ground, sea);
            // Preserve the two authored noise layers and double precision order.
            wet[i] = patches->get_noise_2d(x, y) + detail->get_noise_2d(x, y) * .08;
            wet[i] += pool * .45 + shore * (-.18 + (.32 + .18) * sheltered[i]);
        }
    result["water_distance"] = water_distance;
    result["moisture"] = moisture;
    result["shelter"] = cover;
    return result;
}

PackedInt32Array TerrainKernel::mud_patches(int64_t side, const PackedByteArray &land, const PackedInt32Array &ids,
                                            const PackedFloat64Array &moisture, const PackedFloat64Array &limits,
                                            Vector2i center, int64_t clearing, int64_t minimum) {
    if (side < 1 || side > 4096 || land.size() != side * side || moisture.size() != land.size() ||
        (!ids.is_empty() && ids.size() != land.size()) || limits.is_empty() ||
        clearing < 0 || clearing > 8192 || minimum < 1)
        return {};
    const auto *ground = land.ptr();
    const auto *islands = ids.is_empty() ? nullptr : ids.ptr();
    const auto *wet = moisture.ptr(), *thresholds = limits.ptr();
    const int count = land.size(), fallback = limits.size() - 1;
    std::vector<uint8_t> candidates(count);
    for (int i = 0; i < count; ++i) {
        if (!ground[i]) continue;
        const int id = islands ? islands[i] : -1;
        if (id >= fallback) return {};
        if (wet[i] <= thresholds[id < 0 ? fallback : id]) continue;
        const int64_t dx = i % side - center.x, dy = i / side - center.y;
        candidates[i] = dx * dx + dy * dy > clearing * clearing;
    }
    // Grow patches in the same order as the authoring pass. Discarding a
    // small patch only rewinds this component, retaining the finished cells.
    std::vector<int32_t> cells;
    auto visit = [&](int i) {
        if (!candidates[i]) return;
        candidates[i] = 0;
        cells.push_back(i);
    };
    for (int i = 0; i < count; ++i) {
        if (!candidates[i]) continue;
        const size_t begin = cells.size();
        visit(i);
        for (size_t j = begin; j < cells.size(); ++j) {
            const int cell = cells[j];
            if (cell % side) visit(cell - 1);
            if (cell % side + 1 < side) visit(cell + 1);
            if (cell >= side) visit(cell - side);
            if (cell + side < count) visit(cell + side);
        }
        if (cells.size() - begin < size_t(minimum)) cells.resize(begin);
    }
    PackedInt32Array result;
    if (!cells.empty()) {
        result.resize(cells.size());
        std::copy(cells.begin(), cells.end(), result.ptrw());
    }
    return result;
}
