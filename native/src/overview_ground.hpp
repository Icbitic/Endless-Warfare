#pragma once

#include <godot_cpp/variant/color.hpp>

namespace ew::chart {
// The first four 8x8 planes are the filterable chart. At the base level
// only, retain the 32x32 material indices and their local palette. This
// avoids a second habitat pass at walking-to-map zooms. One index per
// float component keeps the existing immutable PackedColorArray cache.
constexpr int bins = 8 * 8;
constexpr int detail = 4 * bins;
constexpr int palette = detail + 32 * 32 / 4;
constexpr int sea = 0, sand = -1;

inline float &index(godot::Color *data, int cell) {
    return data[detail + cell / 4][cell % 4];
}

inline float index(const godot::Color *data, int cell) {
    return data[detail + cell / 4][cell % 4];
}
} // namespace ew::chart
