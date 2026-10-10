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
    Dictionary start(const String &configuration);
    bool submit(const String &request);
    Array poll();
    void stop();
};
class TerrainKernel : public RefCounted {
    GDCLASS(TerrainKernel, RefCounted)
  protected:
    static void _bind_methods();

  public:
    Dictionary archipelago_geography(Vector2i center, int64_t reach, int64_t seed, int64_t land_seed,
                                     double scale, int64_t family, int64_t composition);
    PackedFloat32Array elevation_grid(Vector2i origin, Vector2i size, int64_t seed, Array arches,
                                      int64_t stride);
    PackedInt32Array feature_grid(Vector2i origin, Vector2i size, Array arches, int64_t stride);
    PackedFloat32Array seabed_grid(Vector2i origin, Vector2i size, int64_t seed, Array arches,
                                   int64_t stride);
    PackedFloat32Array distance_grid(Vector2i size, const PackedByteArray &sources, int64_t radius);
    PackedByteArray shore_band(Vector2i size, const PackedByteArray &land,
                              const PackedInt32Array &seeds, const PackedFloat32Array &widths);
    PackedInt32Array partition_grid(Vector2i size, const PackedInt32Array &reservations, int64_t islands,
                                    const PackedByteArray &mask);
    PackedFloat32Array island_grid(Dictionary recipe, int64_t seed, Array arches, double complexity);
    Dictionary compose_island_grid(Vector2i origin, Vector2i size, const PackedFloat32Array &base,
                                           const PackedInt32Array &features, Rect2i bounds, int64_t code,
                                           const PackedFloat32Array &heights, const PackedByteArray &ocean,
                                           int64_t stride);
    Array land_chunks(Vector2i origin, Vector2i size, const PackedFloat32Array &heights);
    PackedByteArray land_mask(const PackedFloat32Array &heights);
    PackedByteArray smooth_land(Vector2i size, const PackedByteArray &land);
    Dictionary finish_land(const PackedFloat32Array &heights, const PackedByteArray &land,
                           const PackedInt32Array &ids, int64_t main);
    Dictionary land_topology(Vector2i size, const PackedByteArray &land, Vector2i center);
    PackedByteArray ocean_grid(Vector2i size, const PackedByteArray &land);
    PackedFloat32Array coast_profile_grid(Vector2i size, const PackedFloat32Array &heights,
                                        const PackedByteArray &land, const PackedByteArray &ocean,
                                        int64_t radius);
};
} // namespace godot
