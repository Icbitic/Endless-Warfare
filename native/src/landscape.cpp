#include "extension.hpp"
#include <algorithm>
#include <cmath>
#include <vector>
using namespace godot;
namespace {
constexpr int cardinal_x[] = {-1, 1, 0, 0};
constexpr int cardinal_y[] = {0, 0, -1, 1};
// Connectivity and exterior-water batches also serve handcrafted fixtures.
// Production island batches have a smaller budget.
constexpr int64_t max_land_cells = 4096LL * 4096;
double smooth(double a, double b, double v) {
    auto t = std::clamp((v - a) / (b - a), 0.0, 1.0);
    return t * t * (3 - 2 * t);
}
} // namespace

Dictionary TerrainKernel::land_topology(Vector2i size, const PackedByteArray &land, Vector2i center) {
    const int64_t count = int64_t(size.x) * size.y;
    if (size.x < 1 || size.y < 1 || count > max_land_cells || land.size() != count || center.x < 0 ||
        center.y < 0 || center.x >= size.x || center.y >= size.y)
        return {};
    PackedInt32Array ids, shores;
    PackedByteArray mainland;
    ids.resize(count);
    ids.fill(-1);
    mainland.resize(count);
    auto labels = ids.ptrw();
    auto ground = land.ptr();
    Array islands;
    std::vector<int> queue;
    int land_cells = 0;
    for (int first = 0; first < count; ++first) {
        if (!ground[first] || labels[first] >= 0)
            continue;
        int id = islands.size(), x0 = first % size.x, y0 = first / size.x, x1 = x0, y1 = y0;
        queue.clear();
        queue.push_back(first);
        labels[first] = id;
        for (size_t head = 0; head < queue.size(); ++head) {
            int cell = queue[head], x = cell % size.x, y = cell / size.x;
            x0 = std::min(x0, x);
            y0 = std::min(y0, y);
            x1 = std::max(x1, x);
            y1 = std::max(y1, y);
            bool shore = false;
            for (int direction = 0; direction < 4; ++direction) {
                int nx = x + cardinal_x[direction], ny = y + cardinal_y[direction];
                if (nx < 0 || ny < 0 || nx >= size.x || ny >= size.y) {
                    shore = true;
                    continue;
                }
                int next = ny * size.x + nx;
                if (!ground[next]) {
                    shore = true;
                    continue;
                }
                if (labels[next] < 0) {
                    labels[next] = id;
                    queue.push_back(next);
                }
            }
            if (shore)
                shores.append(cell);
        }
        Dictionary island;
        island["id"] = id;
        island["bounds"] = Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1);
        island["cells"] = int(queue.size());
        islands.append(island);
        land_cells += queue.size();
    }
    int start_id = labels[center.y * size.x + center.x], mainland_cells = 0;
    if (start_id >= 0) {
        auto out = mainland.ptrw();
        for (int i = 0; i < count; ++i) {
            out[i] = labels[i] == start_id;
            mainland_cells += out[i];
        }
    }
    Dictionary result;
    result["island_ids"] = ids;
    result["islands"] = islands;
    result["shores"] = shores;
    result["mainland"] = mainland;
    result["land_cells"] = land_cells;
    result["mainland_cells"] = mainland_cells;
    return result;
}

PackedByteArray TerrainKernel::ocean_grid(Vector2i size, const PackedByteArray &land) {
    PackedByteArray result;
    const int64_t count = int64_t(size.x) * size.y;
    if (size.x < 1 || size.y < 1 || count > max_land_cells || land.size() != count)
        return result;
    result.resize(count);
    auto out = result.ptrw();
    auto ground = land.ptr();
    std::vector<int> queue;
    queue.reserve(count);
    auto offer = [&](int cell) {
        if (!ground[cell] && !out[cell]) {
            out[cell] = 1;
            queue.push_back(cell);
        }
    };
    // All border water belongs to the exterior, including authored fixtures
    // whose land can touch a border. Enclosed pools remain unmarked.
    for (int y = 0; y < size.y; ++y) {
        offer(y * size.x);
        offer(y * size.x + size.x - 1);
    }
    for (int x = 0; x < size.x; ++x) {
        offer(x);
        offer((size.y - 1) * size.x + x);
    }
    for (size_t head = 0; head < queue.size(); ++head) {
        int cell = queue[head], x = cell % size.x;
        for (auto next : {cell - 1, cell + 1, cell - size.x, cell + size.x})
            if (next >= 0 && next < count && !(next == cell - 1 && x == 0) &&
                !(next == cell + 1 && x == size.x - 1))
                offer(next);
    }
    return result;
}

PackedFloat32Array TerrainKernel::coast_profile_grid(Vector2i size, const PackedFloat32Array &heights,
                                                   const PackedByteArray &land, const PackedByteArray &ocean,
                                                   int64_t radius) {
    PackedFloat32Array result;
    const int64_t count = int64_t(size.x) * size.y;
    if (size.x < 1 || size.y < 1 || count > 1048576 || heights.size() != count || land.size() != count ||
        ocean.size() != count || radius < 1 || radius > 512)
        return result;
    std::vector<float> distance(count), inland_distance(count);
    auto ground = land.ptr();
    for (int i = 0; i < count; ++i) {
        if (!std::isfinite(heights[i]))
            return result;
        distance[i] = ground[i] ? 0.0f : 100000.0f;
        inland_distance[i] = ground[i] ? 100000.0f : 0.0f;
    }
    constexpr double diagonal = 1.4142135623730951;
    auto relax = [&](int cell, int next, double step) {
        distance[cell] = std::min(double(distance[cell]), double(distance[next]) + step);
        inland_distance[cell] = std::min(double(inland_distance[cell]), double(inland_distance[next]) + step);
    };
    // Linear-time octile transform of the finished coast, never a circular
    // approximation to an island or a noise-dependent shore measurement.
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x) {
            int i = y * size.x + x;
            if (x > 0)
                relax(i, i - 1, 1);
            if (y > 0) {
                relax(i, i - size.x, 1);
                if (x > 0)
                    relax(i, i - size.x - 1, diagonal);
                if (x + 1 < size.x)
                    relax(i, i - size.x + 1, diagonal);
            }
        }
    for (int y = size.y - 1; y >= 0; --y)
        for (int x = size.x - 1; x >= 0; --x) {
            int i = y * size.x + x;
            if (x + 1 < size.x)
                relax(i, i + 1, 1);
            if (y + 1 < size.y) {
                relax(i, i + size.x, 1);
                if (x > 0)
                    relax(i, i + size.x - 1, diagonal);
                if (x + 1 < size.x)
                    relax(i, i + size.x + 1, diagonal);
            }
        }
    // Weather the near-water relief on both sides of sea level. Scaling a
    // signed height preserves every land/water cell while giving moderate
    // regional slopes a low bank and keeping abrupt headlands raised. The
    // profile rejoins the unmodified interior/ocean within fourteen cells.
    std::vector<float> relief(count);
    for (int i = 0; i < count; ++i) {
        double d = (ground[i] ? inland_distance[i] : distance[i]) - .5;
        relief[i] = heights[i] * (.25 + .75 * smooth(6, 14, d));
    }
    result.resize(count);
    auto out = result.ptrw();
    auto exterior = ocean.ptr();
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x) {
            int i = y * size.x + x;
            out[i] = relief[i];
            if (ground[i])
                continue;
            double d = distance[i], depth = -out[i];
            // Preserve the regional relief instead of giving every island
            // the same shallow collar. A centred eight-cell survey suppresses
            // fine coast grain while retaining gentle shelves and steep banks.
            const int left = std::max(0, x - 4), right = std::min(size.x - 1, x + 4);
            const int above = std::max(0, y - 4), below = std::min(size.y - 1, y + 4);
            const double gx = (relief[y * size.x + right] - relief[y * size.x + left]) / std::max(1, right - left);
            const double gy = (relief[below * size.x + x] - relief[above * size.x + x]) / std::max(1, below - above);
            const double grade = std::clamp(std::hypot(gx, gy), .2, 8.0);
            const double shore = std::max(0.0, d - .5);
            double shoal = std::min(depth, shore * (.2 + grade * .8) + shore * shore * .055);
            if (!exterior[i])
                out[i] = -std::min(shoal, 4.0 + d * .18);
            else {
                int border = std::min({x, y, size.x - 1 - x, size.y - 1 - y});
                double edge = d <= 1.01 ? 0 : 1 - smooth(0, std::min(12.0, radius * .12), border);
                out[i] = -(shoal + (-heights[i] - shoal) * edge);
            }
        }
    return result;
}

PackedByteArray TerrainKernel::land_mask(const PackedFloat32Array &heights) {
    if (heights.size() > max_land_cells)
        return {};
    PackedByteArray result;
    result.resize(heights.size());
    auto out = result.ptrw();
    auto source = heights.ptr();
    for (int64_t i = 0; i < heights.size(); ++i)
        out[i] = source[i] > 0.0f;
    return result;
}
PackedByteArray TerrainKernel::smooth_land(Vector2i size, const PackedByteArray &land) {
    int64_t count = int64_t(size.x) * size.y;
    if (size.x < 1 || size.y < 1 || count > max_land_cells || land.size() != count)
        return {};
    auto result = land;
    auto out = result.ptrw();
    auto source = land.ptr();
    for (int y = 1; y < size.y - 1; ++y)
        for (int x = 1; x < size.x - 1; ++x) {
            auto i = y * size.x + x;
            int neighbors = source[i - size.x - 1] + source[i - size.x] + source[i - size.x + 1] +
                            source[i - 1] + source[i + 1] + source[i + size.x - 1] + source[i + size.x] +
                            source[i + size.x + 1];
            if (neighbors <= 2)
                out[i] = 0;
            else if (neighbors >= 6)
                out[i] = 1;
        }
    return result;
}
Dictionary TerrainKernel::finish_land(const PackedFloat32Array &heights, const PackedByteArray &land,
                                      const PackedInt32Array &ids, int64_t main) {
    if (heights.size() > max_land_cells || heights.size() != land.size() || land.size() != ids.size())
        return {};
    auto ground = land;
    auto elevation = heights;
    auto g = ground.ptrw();
    auto h = elevation.ptrw();
    auto components = ids.ptr();
    for (int64_t i = 0; i < ground.size(); ++i) {
        if (g[i] && components[i] != main)
            g[i] = 0;
        h[i] = !g[i] ? std::min(h[i], -0.5f) : std::max(h[i], 0.5f);
    }
    Dictionary result;
    result["land"] = ground;
    result["heights"] = elevation;
    return result;
}
