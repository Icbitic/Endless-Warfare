#pragma once
#include "runtime.hpp"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
namespace godot {
class ClusterKernel : public RefCounted {
    GDCLASS(ClusterKernel, RefCounted)
    ew::Runtime runtime;

  protected:
    static void _bind_methods();

  public:
    int start(const String &configuration);
    bool submit(const String &request);
    Array poll();
    void stop();
};
class TerrainKernel : public RefCounted {
    GDCLASS(TerrainKernel, RefCounted)
  protected:
    static void _bind_methods();

  public:
    PackedFloat32Array seabed_grid(Vector2i origin, Vector2i size, int64_t seed, Array arches,
                                   int64_t stride);
    PackedFloat32Array distance_grid(Vector2i size, const PackedByteArray &sources, int64_t radius);
    PackedInt32Array partition_grid(Vector2i size, const PackedInt32Array &reservations, Array footprints,
                                    const PackedByteArray &mask);
    PackedFloat32Array island_grid(Dictionary recipe, int64_t seed, Array arches, double complexity);
    Dictionary land_topology(Vector2i size, const PackedByteArray &land, Vector2i center);
    PackedByteArray ocean_grid(Vector2i size, const PackedByteArray &land);
    PackedFloat32Array coast_depth_grid(Vector2i size, const PackedFloat32Array &heights,
                                        const PackedByteArray &land, const PackedByteArray &ocean,
                                        int64_t radius);
};
} // namespace godot
