#include "extension.hpp"
#include "chart_coasts.hpp"
#include "content_rules.hpp"
#include <algorithm>
#include <cmath>

namespace godot {
namespace {
constexpr int cells = 1024;
uint16_t word(const uint8_t *data) { return uint16_t(data[0] | (data[1] << 8)); }

// Expand a page once per render job. The server owns all cell choices.
// Pure sea contributes depth but needs no object dictionary or terrain mesh.
bool unpack_detail(Vector2i base, const uint8_t *src, Rect2i area, int stride,
                   Dictionary &chunks, float *heights) {
    for (int c = 0; c < 16; ++c, src += 12 * cells) {
        const Vector2i addr = base * 4 + Vector2i(c % 4, c / 4);
        const Vector2i delta = addr * 32 - area.position;
        PackedFloat32Array elevations;
        elevations.resize(cells);
        float *z = elevations.ptrw();
        uint16_t h = 0;
        bool empty = true;
        for (int i = 0; i < cells; ++i) {
            h += word(src + 2*i);
            z[i] = float(int16_t(h)) / 16.f;
            empty &= src[3*cells+i] == 1 && !src[2*cells+i];
            const int x = delta.x + i%32, y = delta.y + i/32;
            if (x >= 0 && y >= 0 && x < area.size.x && y < area.size.y &&
                x % stride == stride/2 && y % stride == stride/2)
                heights[(y/stride)*(area.size.x/stride) + x/stride] = z[i];
        }
        Dictionary objects;
        for (int layer = 1; layer <= 6; ++layer) {
            const auto ids = src + (3+layer)*cells;
            for (int i = 0; i < cells; ++i) {
                const auto tile = ids[i];
                if (tile == 255) continue;
                if (tile >= ew::ContentRules.size() || ew::ContentRules[tile].layer != layer) return false;
                objects[Vector3i(i%32, i/32, layer)] = tile;
            }
        }
        if (empty && objects.is_empty()) continue;
        PackedInt32Array tiles;
        tiles.resize(cells);
        auto ids = tiles.ptrw();
        PackedByteArray water, decor;
        water.resize(cells);
        auto bodies = water.ptrw();
        for (int i = 0; i < cells; ++i) {
            auto tile = src[3*cells+i];
            if (tile >= ew::ContentRules.size() || ew::ContentRules[tile].layer || src[2*cells+i] > 1)
                return false;
            ids[i] = tile;
            bodies[i] = src[2*cells+i];
        }
        if (std::any_of(src+10*cells,src+12*cells,[](uint8_t v){return v != 0;})) {
            decor.resize(cells*2);
            std::copy_n(src+10*cells,2*cells,decor.ptrw());
        }
        Dictionary chunk;
        chunk["terrain"] = tiles;
        chunk["elevation"] = elevations;
        chunk["water_bodies"] = water;
        chunk["objects"] = objects;
        chunk["settlement"] = decor;
        chunks[addr] = chunk;
    }
    return true;
}
}

// Convert measured quantities to the existing shader's texture channels.
// All inputs are indexed by world tile, including unwrapped date-line copies.
Dictionary RenderKernel::map_fields(Rect2i area, int64_t stride, const Dictionary &pages, bool global_chart) {
    if (stride < 1 || stride > 1024 || (stride & (stride-1)) ||
        area.size.x <= 0 || area.size.y <= 0 || area.size.x % stride || area.size.y % stride ||
        std::abs(int64_t(area.position.x)) > 2000000 || std::abs(int64_t(area.position.y)) > 2000000)
        return {};
    const Vector2i size = area.size / int32_t(stride);
    const int64_t count = int64_t(size.x)*size.y;
    if (count > 10000000 || pages.size() > 1024) return {};
    PackedFloat32Array heights;
    heights.resize(count);
    heights.fill(-1.f);
    auto z = heights.ptrw();
    Dictionary chunks, result;
    PackedByteArray values;
    const int side = stride == 1024 ? 64 : 128;
    const int bytes = stride < 16 ? 8 : 6;
    if (stride > 2) {
        values.resize(count * (stride < 16 ? 8 : 4));
        values.fill(0);
    }
    auto out = values.ptrw();
    ChartCoasts coasts;
    const auto keys = pages.keys();
    for (int64_t k = 0; k < keys.size(); ++k) {
        const Vector2i key = keys[k];
        if (std::abs(int64_t(key.x)) > 20000 || std::abs(int64_t(key.y)) > 20000) return {};
        const PackedByteArray raw = pages[key];
        if (stride <= 2) {
            if (raw.size() != 16*12*cells || !unpack_detail(key,raw.ptr(),area,int(stride),chunks,z)) return {};
            continue;
        }
        const auto extra = raw.size() - side*side*bytes;
        if (extra < 0 || extra % 258 || extra / 258 > side*side || (stride != 256 && extra)) return {};
        if (stride == 256 && global_chart &&
            !coasts.read(size,key,raw.ptr()+side*side*bytes,int(extra))) return {};
        const Vector2i start = key * side - area.position / int32_t(stride);
        for (int y = std::max(0,-start.y); y < std::min(side,size.y-start.y); ++y)
            for (int x = std::max(0,-start.x); x < std::min(side,size.x-start.x); ++x) {
                int i = (y+start.y)*size.x + x+start.x;
                auto src = raw.ptr()+(y*side+x)*bytes;
                if (stride < 16) {
                    z[i] = float(int16_t(word(src))) / 16.f;
                    std::copy_n(src,8,out+8*i);
                } else {
                    float elevation = word(src)/16.f;
                    float depth = word(src+2)/16.f;
                    z[i] = float(src[4])/255.f - .5f;
                    out[4*i] = uint8_t(std::min(255.f,elevation*1.5f));
                    out[4*i+1] = uint8_t(std::round(src[5]*std::sqrt(std::min(1.f,depth/2560.f))));
                    out[4*i+2] = src[5];
                    out[4*i+3] = src[4];
                }
            }
    }
    if (!coasts.pack(*this,result)) return {};
    result["heights"] = heights;
    result["chunks"] = chunks;
    result["values"] = values;
    return result;
}
} // namespace godot
