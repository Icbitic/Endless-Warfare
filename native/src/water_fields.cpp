#include "extension.hpp"
#include "island_survey.hpp"
#include "content_rules.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <limits>

using namespace godot;

namespace {
constexpr int chunk_size = 32, halo = 17, input_size = 66, field_size = 34;
constexpr int input_count = input_size * input_size, field_count = field_size * field_size;
constexpr float reach = 14, max_depth = 128;
constexpr int coarse_step = 8, coarse_size = 7;
using DepthGrid = std::array<float, coarse_size * coarse_size>;

uint8_t byte(double value) { return uint8_t(std::clamp(std::round(value), 0.0, 255.0)); }
Vector2i rounded(Vector2 point) { return Vector2i(point.round()); }

// Generation and streamed shore rendering sample the same three transects.
// A streamed cell can lack elevation until its neighbour arrives.
struct ShoreSurvey {
    double drop = 0, depth = 0, grade = 0;
    int count = 0;

    bool gentle() const { return count && drop / count < 3 && depth / count < 4 && grade / count < 1.1; }
    Vector3 mean() const {
        constexpr float inf = std::numeric_limits<float>::infinity();
        return count ? Vector3(drop, depth, grade) / count : Vector3(inf, inf, inf);
    }
};

ShoreSurvey survey(const uint8_t *land, const float *height, const uint8_t *known,
                   int width, int index, double distance) {
    if ((known && !known[index]) || distance > 1.5) return {};
    const Vector2i point(index % width, index / width);
    auto inside = [width](Vector2i p) { return p.x >= 0 && p.y >= 0 && p.x < width && p.y < width; };
    Vector2 outward;
    for (int dy = -1; dy <= 1; ++dy)
        for (int dx = -1; dx <= 1; ++dx) {
            const auto next = point + Vector2i(dx, dy);
            if (inside(next) && !land[next.y * width + next.x]) outward += Vector2(dx, dy);
        }
    outward.normalize();
    if (outward.length_squared() < .5) return {};
    const Vector2 anchor = Vector2(point) + outward * std::max(0.0, distance - .5);
    const Vector2 tangent(-outward.y, outward.x);
    ShoreSurvey result;
    for (double shift : {-3.0, 0.0, 3.0}) {
        Vector2 coast = anchor + tangent * shift;
        auto a = rounded(coast + outward * 1.5), b = rounded(coast + outward * 5.5);
        auto c = rounded(coast - outward * .5), d = rounded(coast + outward * .5);
        if (!inside(a) || !inside(b) || !inside(c) || !inside(d)) continue;
        const int ai = a.y * width + a.x, bi = b.y * width + b.x;
        const int ci = c.y * width + c.x, di = d.y * width + d.x;
        if ((known && (!known[ai] || !known[bi] || !known[ci] || !known[di])) ||
            land[ai] || land[bi] || !land[ci] || land[di]) continue;
        double near = std::max(0.0, -double(height[ai]));
        result.depth += near;
        result.grade += std::max(0.0, (-height[bi] - near) / 4.0);
        result.drop += std::max(0.0, double(height[ci]) - height[di]);
        ++result.count;
    }
    return result;
}

DepthGrid depth_grid(const float *height, const uint8_t *ponds, int body) {
    DepthGrid result{};
    for (int y = 0; y < coarse_size; ++y)
        for (int x = 0; x < coarse_size; ++x) {
            const int cx = x * coarse_step + halo - coarse_step, cy = y * coarse_step + halo - coarse_step;
            double total = 0, weight = 0;
            for (int dy = -6; dy <= 6; ++dy)
                for (int dx = -6; dx <= 6; ++dx) {
                    const int i = (cy + dy) * input_size + cx + dx;
                    if (height[i] >= 0 || ponds[i] != body) continue;
                    const int w = (7 - std::abs(dx)) * (7 - std::abs(dy));
                    total -= double(height[i]) * w;
                    weight += w;
                }
            if (weight > 0) { result[y * coarse_size + x] = total / weight; continue; }
            int nearest = 129;
            float depth = body ? 2.5f : max_depth;
            for (int dy = -8; dy <= 8; ++dy)
                for (int dx = -8; dx <= 8; ++dx) {
                    const int distance = dx * dx + dy * dy, i = (cy + dy) * input_size + cx + dx;
                    if (distance < nearest && height[i] < 0 && ponds[i] == body) {
                        nearest = distance;
                        depth = -height[i];
                    }
                }
            result[y * coarse_size + x] = depth;
        }
    return result;
}

PackedByteArray seabed(const uint8_t *surface, const float *height, const uint8_t *ponds, bool has_pond) {
    auto ocean = depth_grid(height, ponds, 0);
    auto pond = has_pond ? depth_grid(height, ponds, 1) : DepthGrid{};
    std::array<uint8_t, field_count> corners{};
    auto lerp = [](double a, double b, double t) { return a + (b - a) * t; };
    for (int y = 0; y < field_size; ++y)
        for (int x = 0; x < field_size; ++x) {
            const bool basin = surface[(y * field_size + x) * 4 + 2] > 127;
            const auto &grid = basin && has_pond ? pond : ocean;
            const int cx = (x + 7) / 8, cy = (y + 7) / 8, base = cy * coarse_size + cx;
            // Godot Vector2 fractions are float32, just as in the original sampler.
            const double fx = double(float((x + 7) % 8) / 8), fy = double(float((y + 7) % 8) / 8);
            double depth = lerp(lerp(grid[base], grid[base + 1], fx),
                                lerp(grid[base + coarse_size], grid[base + coarse_size + 1], fx), fy);
            corners[y * field_size + x] = basin ? (depth > 2.5 ? 2 : 1) : (depth < 13 ? 0 : (depth < 34 ? 1 : 2));
        }
    PackedByteArray result;
    result.resize(33 * 33);
    auto out = result.ptrw();
    for (int y = 0; y < 33; ++y)
        for (int x = 0; x < 33; ++x) {
            int i = y * field_size + x;
            out[y * 33 + x] = corners[i] + corners[i + 1] * 3 + corners[i + field_size] * 9 + corners[i + field_size + 1] * 27;
        }
    return result;
}
} // namespace

static PackedFloat32Array distance_grid(Vector2i size, const PackedByteArray &sources,
                                                int64_t radius) {
    PackedFloat32Array result;
    if (size.x < 1 || size.y < 1 || int64_t(size.x) * size.y > 1048576 ||
        sources.size() != int64_t(size.x) * size.y || radius < 1 || radius > 64)
        return result;
    result.resize(sources.size());
    auto out = result.ptrw();
    auto land = sources.ptr();
    const int squared_limit = radius * radius;
    for (int i = 0, n = sources.size(); i < n; ++i)
        out[i] = land[i] ? 0.0f : float(squared_limit + 1);
    // Only sources touching a non-source inside this field can be nearest.
    // Rasterize contiguous rows. The cap above also clips the four corners.
    const int span = int(radius);
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x) {
            int index = y * size.x + x;
            if (!land[index] || ((x == 0 || land[index - 1]) && (x + 1 == size.x || land[index + 1]) &&
                (y == 0 || land[index - size.x]) && (y + 1 == size.y || land[index + size.x])))
                continue;
            const int left = std::max(0, x - span), right = std::min(size.x - 1, x + span);
            for (int py = std::max(0, y - span); py <= std::min(size.y - 1, y + span); ++py) {
                auto *row = out + py * size.x;
                const int dy2 = (py - y) * (py - y);
                for (int px = left; px <= right; ++px)
                    row[px] = std::min(row[px], float(dy2 + (px - x) * (px - x)));
            }
        }
    for (int i = 0, n = sources.size(); i < n; ++i)
        out[i] = std::sqrt(out[i]);
    return result;
}

Dictionary RenderKernel::water_fields(Vector2i coords, const Array &chunks, const PackedFloat32Array &grid) {
    const ew::IslandSurvey island(grid);
    if (!island.valid(grid.size())) return {};
    if (chunks.size() > 9 || std::abs(int64_t(coords.x)) > 31250000 || std::abs(int64_t(coords.y)) > 31250000) return {};
    const Vector2i origin = coords * chunk_size - Vector2i(halo, halo);
    const Rect2i area(origin, Vector2i(input_size, input_size));
    PackedByteArray ground, wet, pools;
    ground.resize(input_count);
    wet.resize(input_count);
    pools.resize(input_count);
    auto *land = ground.ptrw(), *water = wet.ptrw(), *ponds = pools.ptrw();
    std::array<uint8_t, input_count> sand{}, gentle_shores{}, known{};
    std::array<float, input_count> heights;
    if (grid.is_empty()) {
        heights.fill(std::numeric_limits<float>::quiet_NaN());
    } else {
        for (int y = 0; y < input_size; ++y)
            for (int x = 0; x < input_size; ++x) {
                const auto h = island.at(origin.x + x, origin.y + y);
                if (!std::isfinite(h)) return {};
                heights[y * input_size + x] = h;
            }
        known.fill(1);
    }
    bool has_pond = false;
    for (int part = 0; part < chunks.size(); ++part) {
        Dictionary chunk = chunks[part];
        if (!chunk.has("coords") || !chunk.has("terrain") || !chunk.has("elevation") || !chunk.has("water_bodies")) return {};
        Vector2i address = chunk["coords"];
        if (std::abs(int64_t(address.x) - coords.x) > 1 || std::abs(int64_t(address.y) - coords.y) > 1) return {};
        Vector2i base = address * chunk_size;
        PackedInt32Array terrain = chunk["terrain"];
        PackedFloat32Array elevation = chunk["elevation"];
        PackedByteArray bodies = chunk["water_bodies"];
        if (terrain.size() != 1024 || bodies.size() != 1024 || (!elevation.is_empty() && elevation.size() != 1024)) return {};
        const auto *tiles = terrain.ptr();
        const auto *levels = elevation.ptr();
        const auto *basins = bodies.ptr();
        auto overlap = Rect2i(base, Vector2i(chunk_size, chunk_size)).intersection(area);
        for (int y = overlap.position.y; y < overlap.get_end().y; ++y)
            for (int x = overlap.position.x; x < overlap.get_end().x; ++x) {
                const int i = (y - origin.y) * input_size + x - origin.x, cell = (y - base.y) * chunk_size + x - base.x;
                if (!ew::valid_tile(tiles[cell]) || ew::ContentRules[tiles[cell]].layer != int(ew::Layer::TERRAIN)) return {};
                land[i] = ew::has_flag(tiles[cell], ew::ContentFlag::LAND);
                sand[i] = ew::has_flag(tiles[cell], ew::ContentFlag::SANDY_SUBSTRATE);
                gentle_shores[i] = ew::has_flag(tiles[cell], ew::ContentFlag::GENTLE_SHORE);
                if (levels) {
                    if (!std::isfinite(levels[cell])) return {};
                    heights[i] = levels[cell];
                    known[i] = 1;
                }
                ponds[i] = !land[i] && basins[cell] == 1;
                has_pond |= ponds[i] != 0;
            }
    }
    const Vector2i size(input_size, input_size);
    const auto sea_field = distance_grid(size, ground, int(reach));
    for (int i = 0; i < input_count; ++i) water[i] = 1 - land[i];
    const auto land_field = distance_grid(size, wet, int(reach));
    const auto pond_field = has_pond ? distance_grid(size, pools, int(reach)) : PackedFloat32Array();
    const auto *distances = sea_field.ptr(), *banks = land_field.ptr(), *pond_distances = pond_field.ptr();
    std::array<float, input_count> signed_distance{}, shoreline{};
    for (int i = 0; i < input_count; ++i) {
        signed_distance[i] = land[i] ? -std::max(0.0, banks[i] - .5) : std::max(0.0, distances[i] - .5);
        if (std::isnan(heights[i])) heights[i] = land[i] ? 1.f : -(0.7 + std::min(distances[i], reach) * .85);
    }
    for (int y = halo - 2; y < halo + chunk_size + 2; ++y)
        for (int x = halo - 2; x < halo + chunk_size + 2; ++x) {
            const int i = y * input_size + x, a = i - input_size, b = i + input_size;
            shoreline[i] = (double(signed_distance[a - 1]) + signed_distance[a] * 2.0 + signed_distance[a + 1] +
                            signed_distance[i - 1] * 2.0 + signed_distance[i] * 4.0 + signed_distance[i + 1] * 2.0 +
                            signed_distance[b - 1] + signed_distance[b] * 2.0 + signed_distance[b + 1]) / 16.0;
        }
    PackedByteArray surface, coast, profiles;
    surface.resize(field_count * 4);
    coast.resize(field_count * 4);
    profiles.resize(field_count);
    auto out = surface.ptrw(), edge = coast.ptrw(), profile = profiles.ptrw();
    for (int y = 0; y < field_size; ++y)
        for (int x = 0; x < field_size; ++x) {
            const int i = (y + halo - 1) * input_size + x + halo - 1, dst = (y * field_size + x) * 4;
            Vector2 normal(shoreline[i + 1] - shoreline[i - 1], shoreline[i + input_size] - shoreline[i - input_size]);
            normal.normalize();
            if (land[i] && banks[i] <= 1.5)
                profile[y * field_size + x] = gentle_shores[i] ||
                    survey(land, heights.data(), known.data(), input_size, i, banks[i]).gentle();
            bool pond = ponds[i];
            if (land[i] && has_pond && banks[i] < reach && pond_distances[i] <= banks[i]) pond = true;
            int bed = i;
            if (land[i] && banks[i] < reach) {
                auto offset = rounded(normal * (banks[i] + .75));
                Vector2i p = Vector2i(x + halo - 1, y + halo - 1) + offset;
                p.x = std::clamp(p.x, 1, input_size - 2);
                p.y = std::clamp(p.y, 1, input_size - 2);
                bed = p.y * input_size + p.x;
            }
            double depth = std::max(0.0, -double(heights[bed]));
            if (pond) depth = std::min(depth, 4.0);
            out[dst] = byte(std::sqrt(std::clamp(depth / max_depth, 0.0, 1.0)) * 255);
            out[dst + 1] = byte((.5 + shoreline[i] / (reach * 2.0)) * 255);
            out[dst + 2] = pond ? 255 : 0;
            // A is intentionally unused. Seabed slope belonged to removed
            // physical-wave experiments; the authored water never samples it.
            edge[dst] = byte((normal.x * .5 + .5) * 255);
            edge[dst + 1] = byte((normal.y * .5 + .5) * 255);
            int sandy = 0;
            for (int dy = -1; dy <= 1; ++dy)
                for (int dx = -1; dx <= 1; ++dx) sandy += sand[i + dy * input_size + dx];
            edge[dst + 3] = byte(sandy / 9.0 * 255);
        }
    Dictionary result;
    result["surface"] = surface;
    result["coast"] = coast;
    result["profiles"] = profiles;
    result["seabed"] = seabed(out, heights.data(), ponds, has_pond);
    return result;
}

PackedByteArray RenderKernel::seabed_tiles(const PackedByteArray &surface,
                                           const PackedFloat32Array &heights,
                                           const PackedByteArray &ponds) {
    if (surface.size() != field_count * 4 || heights.size() != input_count || ponds.size() != input_count) return {};
    bool has_pond = false;
    for (int i = 0; i < input_count; ++i) {
        if (!std::isfinite(heights[i]) || ponds[i] > 1) return {};
        has_pond |= ponds[i] != 0;
    }
    return seabed(surface.ptr(), heights.ptr(), ponds.ptr(), has_pond);
}
