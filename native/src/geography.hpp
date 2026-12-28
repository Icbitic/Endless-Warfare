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
        const float *elevation;
        const int32_t *labels;
        godot::Ref<godot::FastNoiseLite> detail;
    };
    int64_t seed;
    std::vector<Region> regions;
    std::unordered_map<uint64_t, double> background_cache;
    // Warped coast samples regularly cross into a neighbouring lattice
    // square and back. Keep those stencils local to this sampler.
    struct Patch {
        godot::Vector2i cell;
        bool valid = false, coastal = false;
        std::array<std::array<double, 4>, 4> rows;
    };
    std::array<Patch, 16> patches;
    double at(int64_t x, int64_t y);
    double interpolate(godot::Vector2i cell, godot::Vector2 offset, double *slope = nullptr);
    double warped_height(godot::Vector2i cell, double complexity, godot::Vector2 &offset);
    int identity(godot::Vector2i cell, godot::Vector2 offset) const;

  public:
    struct Surface { double height; int feature; };
    OceanField(int64_t seed_value, const godot::Array &arches);
    static double background(godot::Vector2i cell, int64_t seed_value);
    Surface surface(godot::Vector2i cell, double complexity = 1.0);
    int feature(godot::Vector2i cell);
    double sample(godot::Vector2i cell, double complexity = 1.0);
    double island_height(godot::Vector2i cell, double complexity, int code);
};
} // namespace ew::geography
