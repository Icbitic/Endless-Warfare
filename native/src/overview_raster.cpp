#include "extension.hpp"
#include "island_survey.hpp"
#include "overview_ground.hpp"
#include <algorithm>
#include <array>
#include <cmath>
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
} // namespace

// Distribute one planted crown across the four-cell bins, including adjacent
// chunks. Each cached base chunk is copied on its first write, never per bin.
Dictionary RenderKernel::overview_canopy(const Dictionary &base, const Array &roots, double scale) {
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

Dictionary RenderKernel::overview_raster(Vector2i origin, Vector2i size, int64_t stride, const Array &known,
                                          const Dictionary &chunks, const PackedByteArray &bins,
                                          const PackedFloat32Array &heights, bool streamed) {
    const int64_t count = int64_t(size.x) * size.y;
    if (size.x <= 0 || size.y <= 0 || count > 1048576 || stride <= 0 ||
        (streamed && heights.size() != count))
        return {};
    // Streamed maps supply a sampled grid. Finite previews share one complete
    // survey across scales, retaining the legacy tile-only path for hand maps.
    const ew::IslandSurvey island(heights);
    if (!streamed && !island.valid(heights.size())) return {};
    const bool surveyed = streamed || !heights.is_empty();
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
    if (!bins.is_empty() && (bins.size() != 8 * count || (stride != 4 && stride != 8))) return {};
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
            double height = streamed ? heights[i] : island.at(point.x, point.y);
            if (!surveyed) {
                value = loaded.sample(point);
                height = (double(value[0].a) - 0.5) * 64.0;
            }
            if (!bins.is_empty()) {
                const uint8_t *b = bins.ptr() + i*8;
                const float cell = 1.f / float(stride*stride);
                value[0].r = 1.f - std::exp(-float(b[2])*cell*12.f);
                value[0].b = float(b[3])*cell;
                value[1] = Color(b[4], b[5], b[6], b[7])*cell;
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

PackedByteArray RenderKernel::overview_contours(Vector2i size, const PackedFloat32Array &heights) {
    if (size.x < 1 || size.y < 1 || int64_t(size.x) * size.y > 10000000 ||
        int64_t(size.x) * size.y != heights.size()) return {};
    const auto *height = heights.ptr();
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
} // namespace godot
