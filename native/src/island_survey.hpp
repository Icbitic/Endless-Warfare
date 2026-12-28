#pragma once

#include <godot_cpp/variant/packed_float32_array.hpp>
#include <algorithm>
#include <cmath>

namespace ew {
// A finite island has a complete square survey but stores only occupied
// chunks. Both views read the same field, even where there is no chunk.
// Join the outer water collar to the 128 m offshore paint outside the map.
struct IslandSurvey {
    const float *cells;
    int side;
    explicit IslandSurvey(const godot::PackedFloat32Array &grid)
        : cells(grid.ptr()), side(int(std::sqrt(double(grid.size())))) {}

    bool valid(int64_t count) const { return int64_t(side) * side == count; }

    float at(int x, int y) const {
        constexpr float offshore = -128.0f;
        if (x < 0 || y < 0 || x >= side || y >= side) return offshore;
        float h = cells[int64_t(y) * side + x];
        int edge = std::min({x, y, side - 1 - x, side - 1 - y});
        int margin = std::clamp(side / 8, 1, 32);
        if (edge >= margin || h > 0.0f) return h;
        float u = float(edge) / margin;
        return offshore + (h - offshore) * (u * u * (3.0f - 2.0f * u));
    }
};
} // namespace ew
