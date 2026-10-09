#pragma once
#include <godot_cpp/classes/fast_noise_lite.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/vector2i.hpp>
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
        godot::Vector2i chunk_origin, chunk_size;
        godot::PackedInt32Array owners;
        godot::Ref<godot::FastNoiseLite> detail;
    };
    int64_t seed;
    std::vector<Region> regions;
    std::unordered_map<uint64_t, double> background_cache;
    double at(int64_t x, int64_t y);

  public:
    OceanField(int64_t seed_value, const godot::Array &arches);
    static double background(godot::Vector2i cell, int64_t seed_value);
    double sample(godot::Vector2i cell, double complexity = 1.0);
};
} // namespace ew::geography
