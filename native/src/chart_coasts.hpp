#pragma once
#include "extension.hpp"
#include <algorithm>
#include <array>
#include <vector>

namespace godot {
// Each 256 m block stores the server's 16 m vertices. Only blocks with land
// or a crossing are sent. Pack four neighbouring blocks per 512 m tile.
class ChartCoasts {
    static constexpr int block = 16, group = 2, tile = group * block;
    static constexpr int pitch = tile + 2; // one vertex of bilinear overlap
    static constexpr int pad = 1 + 6; // overlap and overview_contours' radius
    static constexpr int extent = tile + 2 * pad;
    // Four independent distance fields share the channels of a texel. This
    // keeps the texture within 8192 on both axes on a dense world.
    static constexpr int across = 224;
    using Blocks = std::array<const uint8_t *, group * group>;
    int width = 0, height = 0;
    std::vector<int> slots;
    std::vector<Blocks> tiles;
    int index(int x, int y) const { return (y/group)*(width/group) + x/group; }
    static int quadrant(int x, int y) { return (y % group)*group + x%group; }

    void survey(int x, int y, float *z) const {
        std::fill_n(z, extent * extent, -.5f);
        for (int j = -1; j <= group; ++j) {
            int by = y * group + j;
            if (by < 0 || by >= height) continue;
            for (int i = -1; i <= group; ++i) {
                int bx = (x * group + i + width) % width;
                auto data = tiles[slots[index(bx, by)]][quadrant(bx, by)];
                if (!data) continue;
                int dx = pad + i * block, dy = pad + j * block;
                for (int v = std::max(0,-dy); v < std::min(block,extent-dy); ++v)
                    for (int u = std::max(0,-dx); u < std::min(block,extent-dx); ++u)
                        z[(dy+v)*extent+dx+u] = data[v*block+u] / 255.f - .5f;
            }
        }
    }
public:
    // Raw blocks live in the immutable pages held throughout map_fields().
    bool read(Vector2i size, Vector2i key, const uint8_t *src, int bytes) {
        if (slots.empty()) {
            width = size.x - 2;
            height = size.y - 2;
            if (width <= 0 || height <= 0 || width%256 || height%256) return false;
            slots.resize((width/group)*(height/group));
            tiles.emplace_back(); // slot zero is open ocean
        }
        const int left = width/2 + key.x*128, top = height/2 + key.y*128;
        // The apron contains duplicate pages at the date line.
        if (left < 0 || left >= width || top < 0 || top >= height) return true;
        for (int k = 0; k < bytes; k += 258) {
            int cell = src[k] + 256 * src[k+1];
            if (cell >= 128 * 128) return false;
            int x = left + cell%128, y = top + cell/128;
            auto &slot = slots[index(x,y)];
            if (slot == 0) {
                slot = int(tiles.size());
                tiles.emplace_back();
            }
            auto &entry = tiles[slot][quadrant(x,y)];
            if (entry) return false;
            entry = src + k + 2;
        }
        return true;
    }

    bool pack(RenderKernel &kernel, Dictionary &out) const {
        if (slots.empty()) return true;
        const int lines = (int(tiles.size()) + across*4-1) / (across*4);
        if (lines * pitch > 8192) return false;
        PackedByteArray lookup, coasts;
        lookup.resize(slots.size()*3);
        lookup.fill(0);
        coasts.resize(across * pitch * lines * pitch * 4);
        coasts.fill(0);
        auto p = lookup.ptrw();
        auto dest = coasts.ptrw();
        PackedFloat32Array heights;
        heights.resize(extent * extent);
        for (int i = 0; i < int(slots.size()); ++i) {
            int slot = slots[i];
            if (!slot) continue;
            int tx = (slot/4)%across, ty = slot/(across*4), lane = slot%4;
            p[3*i] = uint8_t(tx);
            p[3*i+1] = uint8_t(ty);
            p[3*i+2] = uint8_t(lane);
            survey(i % (width/group), i / (width/group), heights.ptrw());
            auto distances = kernel.overview_contours(Vector2i(extent,extent), heights);
            auto src = distances.ptr() + (pad-1)*(extent+1);
            for (int v = 0; v < pitch; ++v) {
                auto row = dest + ((ty*pitch+v)*across+tx)*pitch*4 + lane;
                for (int u = 0; u < pitch; ++u) row[4*u] = src[v*extent+u];
            }
        }
        out["coast_index"] = lookup;
        out["coast_grid"] = Vector2i(width/group, height/group);
        out["coast_tiles"] = coasts;
        out["coast_size"] = Vector2i(across*pitch, lines*pitch);
        return true;
    }
};
} // namespace godot
