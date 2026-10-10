#include "extension.hpp"
#include "geography.hpp"
#include <algorithm>
#include <cmath>
#include <functional>
#include <limits>
#include <queue>
#include <tuple>
#include <vector>
using namespace godot;
using ew::geography::OceanField;

namespace {
bool valid_grid(Vector2i origin, Vector2i size, int64_t stride) {
    return size.x > 0 && size.y > 0 && int64_t(size.x) * size.y <= 1048576 && stride >= 1 && stride <= 1024 &&
           int64_t(origin.x) + int64_t(size.x - 1) * stride <= std::numeric_limits<int32_t>::max() &&
           int64_t(origin.y) + int64_t(size.y - 1) * stride <= std::numeric_limits<int32_t>::max();
}
int floor_chunk(int value) { return int(std::floor(double(value) / 32)); }
} // namespace

PackedFloat32Array TerrainKernel::elevation_grid(Vector2i origin, Vector2i size, int64_t seed, Array arches,
                                             int64_t stride) {
    PackedFloat32Array result;
    if (!valid_grid(origin, size, stride))
        return result;
    OceanField field(seed, arches);
    result.resize(size.x * size.y);
    auto out = result.ptrw();
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x)
            out[y * size.x + x] = field.sample(origin + Vector2i(x * stride, y * stride));
    return result;
}

PackedFloat32Array TerrainKernel::seabed_grid(Vector2i origin, Vector2i size, int64_t seed, Array arches,
                                             int64_t stride) {
    auto result = elevation_grid(origin, size, seed, arches, stride);
    auto out = result.ptrw();
    for (int i = 0; i < result.size(); ++i)
        out[i] = std::min(out[i], -1.0f);
    return result;
}

PackedInt32Array TerrainKernel::feature_grid(Vector2i origin, Vector2i size, Array arches, int64_t stride) {
    PackedInt32Array result;
    if (!valid_grid(origin, size, stride))
        return result;
    OceanField field(0, arches);
    result.resize(size.x * size.y);
    auto out = result.ptrw();
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x)
            out[y * size.x + x] = field.feature(origin + Vector2i(x * stride, y * stride));
    return result;
}

Dictionary TerrainKernel::compose_island_grid(Vector2i origin, Vector2i size,
        const PackedFloat32Array &base, const PackedInt32Array &features, Rect2i bounds, int64_t code,
        const PackedFloat32Array &heights, const PackedByteArray &ocean, int64_t stride) {
    const int64_t count = int64_t(size.x) * size.y;
    if (!valid_grid(origin, size, stride) || !valid_grid(bounds.position, bounds.size, 1) || code < 1 ||
        base.size() != count || features.size() != count || heights.size() != int64_t(bounds.size.x) * bounds.size.y ||
        ocean.size() != heights.size())
        return {};
    auto composed = base;
    auto owners = features;
    auto out = composed.ptrw();
    auto identity = owners.ptrw();
    const auto overlay = heights.ptr();
    const auto exterior = ocean.ptr();
    for (int y = 0; y < size.y; ++y) {
        const int64_t local_y = int64_t(origin.y) + y * stride - bounds.position.y;
        if (local_y < 0 || local_y >= bounds.size.y) continue;
        for (int x = 0; x < size.x; ++x) {
            const int64_t local_x = int64_t(origin.x) + x * stride - bounds.position.x;
            if (local_x < 0 || local_x >= bounds.size.x) continue;
            const int index = y * size.x + x;
            const int local = local_y * bounds.size.x + local_x;
            const float height = overlay[local];
            // Finished land and enclosed basins own their entire footprint.
            // Coarse feature IDs cannot classify the interior of a lake.
            // Overlapping exterior-water aprons use the shallowest slope.
            if (!exterior[local]) {
                identity[index] = code;
                out[index] = height;
            } else if (identity[index] == code)
                out[index] = height;
            else if (identity[index] == 0)
                out[index] = std::max(out[index], height);
        }
    }
    Dictionary result;
    result["heights"] = composed;
    result["features"] = owners;
    return result;
}

Array TerrainKernel::land_chunks(Vector2i origin, Vector2i size, const PackedFloat32Array &heights) {
    Array result;
    if (!valid_grid(origin, size, 1) || heights.size() != int64_t(size.x) * size.y) return result;
    const Vector2i first(floor_chunk(origin.x), floor_chunk(origin.y));
    const Vector2i last(floor_chunk(origin.x + size.x - 1), floor_chunk(origin.y + size.y - 1));
    const int width = last.x - first.x + 1;
    std::vector<bool> occupied(width * (last.y - first.y + 1), false);
    const auto in = heights.ptr();
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x)
            if (in[y * size.x + x] > 0)
                occupied[(floor_chunk(origin.y + y) - first.y) * width + floor_chunk(origin.x + x) - first.x] = true;
    for (int i = 0; i < int(occupied.size()); ++i)
        if (occupied[i]) result.append(first + Vector2i(i % width, i / width));
    return result;
}

PackedFloat32Array TerrainKernel::distance_grid(Vector2i size, const PackedByteArray &sources,
                                                int64_t radius) {
    PackedFloat32Array result;
    if (size.x < 1 || size.y < 1 || int64_t(size.x) * size.y > 1048576 ||
        sources.size() != int64_t(size.x) * size.y || radius < 1 || radius > 64)
        return result;
    result.resize(sources.size());
    auto out = result.ptrw();
    auto land = sources.ptr();
    const int squared_limit = radius * radius;
    for (int i = 0; i < sources.size(); ++i)
        out[i] = land[i] ? 0.0f : float(squared_limit + 1);
    struct Offset { int x, y, squared; };
    std::vector<Offset> stencil;
    for (int y = -radius; y <= radius; ++y)
        for (int x = -radius; x <= radius; ++x)
            if (x * x + y * y <= squared_limit)
                stencil.push_back({x, y, x * x + y * y});
    // Only boundary sources can be nearest to water. A bounded circular
    // stencil gives exact Euclidean distances without a tile-sized world grid.
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x) {
            int index = y * size.x + x;
            if (!land[index] || (x > 0 && y > 0 && x + 1 < size.x && y + 1 < size.y &&
                land[index - 1] && land[index + 1] && land[index - size.x] && land[index + size.x]))
                continue;
            for (const auto &offset : stencil) {
                int nx = x + offset.x, ny = y + offset.y;
                if (nx >= 0 && ny >= 0 && nx < size.x && ny < size.y) {
                    auto &value = out[ny * size.x + nx];
                    value = std::min(value, float(offset.squared));
                }
            }
        }
    for (int i = 0; i < sources.size(); ++i)
        out[i] = std::sqrt(out[i]);
    return result;
}

PackedByteArray TerrainKernel::shore_band(Vector2i size, const PackedByteArray &land,
        const PackedInt32Array &seeds, const PackedFloat32Array &widths) {
    const int64_t count = int64_t(size.x) * size.y;
    if (size.x < 1 || size.y < 1 || count > 1048576 || land.size() != count || seeds.size() != widths.size())
        return {};
    for (int i = 0; i < seeds.size(); ++i)
        if (seeds[i] < 0 || seeds[i] >= count || !land[seeds[i]] ||
            !std::isfinite(widths[i]) || widths[i] < 0 || widths[i] > 16)
            return {};
    PackedByteArray result;
    result.resize(count);
    auto out = result.ptrw();
    // Union of coast-attached discs. Neighbouring stretches overlap instead
    // of inheriting arbitrary nearest-source widths; ends taper into arcs.
    // A bounded native raster keeps cost proportional to coast length.
    for (int i = 0; i < seeds.size(); ++i) {
        if (widths[i] < 0.5f) continue;
        const int cx = seeds[i] % size.x, cy = seeds[i] / size.x;
        const int radius = int(std::floor(widths[i]));
        const float squared = widths[i] * widths[i];
        for (int y = std::max(0, cy - radius); y <= std::min(size.y - 1, cy + radius); ++y)
            for (int x = std::max(0, cx - radius); x <= std::min(size.x - 1, cx + radius); ++x) {
                const int cell = y * size.x + x;
                if (land[cell] && (x - cx) * (x - cx) + (y - cy) * (y - cy) <= squared)
                    out[cell] = 1;
            }
    }
    return result;
}

PackedInt32Array TerrainKernel::partition_grid(Vector2i size, const PackedInt32Array &reservations,
                                               int64_t islands, const PackedByteArray &mask) {
    PackedInt32Array result;
    const int64_t count = int64_t(size.x) * size.y;
    if (size.x < 1 || size.y < 1 || count > 1048576 || reservations.size() != count || mask.size() != count)
        return result;
    if (islands < 1 || islands > 4096)
        return result;
    for (int64_t i = 0; i < count; ++i)
        if (reservations[i] < 0 || reservations[i] > islands || (reservations[i] && !mask[i]))
            return result;
    result = reservations;
    auto owners = result.ptrw();
    auto allowed = mask.ptr();
    using Candidate = std::tuple<int64_t, int32_t, int64_t, int64_t>;
    std::priority_queue<Candidate, std::vector<Candidate>, std::greater<Candidate>> pending;
    std::vector<int64_t> best_distance(count, std::numeric_limits<int64_t>::max());
    std::vector<int32_t> best_owner(count, 0);
    auto offer = [&](int64_t index, int32_t code, int64_t source) {
        int x = index % size.x;
        for (auto next : {index - size.x, index - 1, index + 1, index + size.x}) {
            if (next < 0 || next >= count || (next == index - 1 && x == 0) ||
                (next == index + 1 && x == size.x - 1) || !allowed[next] || owners[next])
                continue;
            int64_t dx = next % size.x - source % size.x;
            int64_t dy = next / size.x - source / size.x;
            int64_t distance = dx * dx + dy * dy;
            if (distance < best_distance[next] || (distance == best_distance[next] && code < best_owner[next])) {
                best_distance[next] = distance;
                best_owner[next] = code;
                pending.emplace(distance, code, next, source);
            }
        }
    };
    for (int64_t i = 0; i < count; ++i)
        if (owners[i])
            offer(i, owners[i], i);
    while (!pending.empty()) {
        auto [distance, code, index, source] = pending.top();
        pending.pop();
        if (owners[index] || distance != best_distance[index] || code != best_owner[index])
            continue;
        // The offering chunk already has this owner and never changes. Every
        // assignment therefore preserves cardinal connectivity to its island.
        owners[index] = code;
        offer(index, code, source);
    }
    for (int64_t i = 0; i < count; ++i)
        if (allowed[i] && !owners[i])
            return PackedInt32Array();
    return result;
}
PackedFloat32Array TerrainKernel::island_grid(Dictionary recipe, int64_t seed, Array arches,
                                              double complexity) {
    Rect2i bounds = recipe["bounds"];
    PackedFloat32Array result;
    if (arches.is_empty() || bounds.size.x < 1 || bounds.size.y < 1 || int64_t(bounds.size.x) * bounds.size.y > 1048576)
        return result;
    OceanField field(seed, arches);
    int code = recipe["code"];
    result.resize(bounds.size.x * bounds.size.y);
    auto out = result.ptrw();
    for (int y = 0; y < bounds.size.y; ++y)
        for (int x = 0; x < bounds.size.x; ++x) {
            Vector2i p = bounds.position + Vector2i(x, y);
            double height = field.sample(p, complexity);
            out[y * bounds.size.x + x] = field.feature(p) != code ? std::min(height, -1.0) : height;
        }
    return result;
}
