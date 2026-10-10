#pragma once
#include <godot_cpp/classes/fast_noise_lite.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/vector2i.hpp>
#include <array>
#include <unordered_map>
#include <vector>

namespace ew::geography {
// The signed regional landscape is shared by land discovery, streamed terrain
// and bathymetry. All interpolation uses the same integer-addressed lattice.
constexpr int grid_step = 16;
class OceanField {
    struct Region {
        godot::Vector2i origin, size, center;
        double reach;
        godot::PackedFloat32Array heights;
        godot::PackedInt32Array features;
        godot::Ref<godot::FastNoiseLite> detail;
    };
    int64_t seed;
    std::vector<Region> regions;
    std::unordered_map<uint64_t, double> background_cache;
    // One bounded interpolation patch per sampler. Dense scans reuse its four
    // horizontal cubics for sixteen cells; no global interpolation cache.
    godot::Vector2i patch_cell;
    bool patch_valid = false;
    std::array<std::array<double, 4>, 4> patch;
    double at(int64_t x, int64_t y);

  public:
    OceanField(int64_t seed_value, const godot::Array &arches);
    static double background(godot::Vector2i cell, int64_t seed_value);
    int feature(godot::Vector2i cell) const;
    double sample(godot::Vector2i cell, double complexity = 1.0);
};
} // namespace ew::geography
