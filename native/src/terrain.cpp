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
PackedFloat32Array TerrainKernel::elevation_grid(Vector2i origin, Vector2i size, int64_t seed, Array arches,
                                             int64_t stride) {
    PackedFloat32Array result;
    if (size.x < 1 || size.y < 1 || int64_t(size.x) * size.y > 1048576 || stride < 1 || stride > 1024 ||
        int64_t(origin.x) + (size.x - 1) * stride > std::numeric_limits<int32_t>::max() ||
        int64_t(origin.y) + (size.y - 1) * stride > std::numeric_limits<int32_t>::max())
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
    if (size.x < 1 || size.y < 1 || int64_t(size.x) * size.y > 1048576 || stride < 1 || stride > 1024 ||
        int64_t(origin.x) + (size.x - 1) * stride > std::numeric_limits<int32_t>::max() ||
        int64_t(origin.y) + (size.y - 1) * stride > std::numeric_limits<int32_t>::max())
        return result;
    OceanField field(0, arches);
    result.resize(size.x * size.y);
    auto out = result.ptrw();
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x)
            out[y * size.x + x] = field.feature(origin + Vector2i(x * stride, y * stride));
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
