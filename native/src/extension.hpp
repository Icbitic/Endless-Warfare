#pragma once
#include "runtime.hpp"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/vector4.hpp>
#include <godot_cpp/variant/packed_vector4_array.hpp>
#include <godot_cpp/variant/rect2.hpp>
#include <godot_cpp/variant/typed_array.hpp>
#include <vector>
#include <godot_cpp/variant/packed_float64_array.hpp>
namespace godot {
class Image;
class AStarGrid2D;
class FastNoiseLite;
class ClusterKernel : public RefCounted {
    GDCLASS(ClusterKernel, RefCounted)
    ew::Runtime runtime;

  protected:
    static void _bind_methods();

  public:
    static String content_fingerprint();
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
    static TypedArray<Vector2i> trail_curve(Vector2 start, Vector2 first, Vector2 second, Vector2 end);
    static PackedFloat64Array road_costs(int64_t side, const PackedByteArray &land,
        const Dictionary &terrain, const PackedByteArray &walkable, Vector2i center,
        int64_t clearance, const Ref<FastNoiseLite> &noise);
    static void prepare_road_grid(const Ref<AStarGrid2D> &grid, int64_t side, const PackedFloat64Array &costs);
    Dictionary archipelago_geography(Vector2i center, int64_t reach, int64_t seed, int64_t land_seed,
                                     double scale, int64_t family, int64_t composition, double erosion);
    PackedFloat32Array elevation_grid(Vector2i origin, Vector2i size, int64_t seed, Array arches,
                                      int64_t stride);
    PackedInt32Array feature_grid(Vector2i origin, Vector2i size, Array arches, int64_t stride);
    PackedFloat32Array seabed_grid(Vector2i origin, Vector2i size, int64_t seed, Array arches,
                                   int64_t stride);
    PackedFloat32Array distance_grid(Vector2i size, const PackedByteArray &sources, int64_t radius);
    PackedVector3Array shore_surveys(int64_t width, const PackedByteArray &land,
                                    const PackedFloat32Array &heights, const PackedInt32Array &shores);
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
    Dictionary materialize_island(int64_t side, const PackedByteArray &land, const PackedByteArray &ocean);
    PackedFloat32Array island_relief(int64_t side, Vector2i coords, const PackedFloat32Array &heights);
    PackedByteArray land_mask(const PackedFloat32Array &heights);
    PackedByteArray smooth_land(Vector2i size, const PackedByteArray &land);
    Dictionary finish_land(const PackedFloat32Array &heights, const PackedByteArray &land,
                           const PackedInt32Array &ids, int64_t main);
    Dictionary land_topology(Vector2i size, const PackedByteArray &land, Vector2i center);
    PackedByteArray ocean_grid(Vector2i size, const PackedByteArray &land);
    PackedFloat32Array island_shelf(const PackedFloat32Array &heights);
    PackedFloat32Array coast_profile_grid(Vector2i size, const PackedFloat32Array &heights,
                                        const PackedByteArray &land, const PackedByteArray &ocean,
                                        int64_t radius);
    Dictionary water_fields(Vector2i coords, const Array &chunks, const PackedFloat32Array &survey);
    PackedByteArray seabed_tiles(const PackedByteArray &surface, const PackedFloat32Array &heights,
                                const PackedByteArray &ponds);
    Dictionary domain_envelope(Vector2i size, const PackedInt32Array &owners,
                               const PackedByteArray &coast, const PackedFloat32Array &depths,
                               int64_t coastal_reach, int64_t shelf_reach, double shelf_depth,
                               int64_t closing_radius);
    Array project_mesh(const Array &source, int64_t mode);
    Dictionary canopy_field(const Dictionary &roots, Vector2i origin, Vector2i halo,
                            const PackedInt32Array &layers, double margin, int64_t width);
    PackedByteArray contact_masks(const Array &templates, const Array &poses, int64_t pixels,
                                  int64_t margin, int64_t stride, double ground_scale);
    PackedByteArray stamp_masks(int64_t size, const Array &masks, const PackedInt32Array &stamps);
    static Vector2i island_landscape(Vector2i cell, int64_t seed, double height, int64_t coast, int64_t pool);
    Dictionary habitat_fields(Vector2i coords, const Array &chunks, int64_t map_size, bool overview);
    Dictionary habitat_samples(Vector2i base, int64_t seed, int64_t leaf_volume, const Dictionary &fields);
    Dictionary habitat_layout(Vector2i base, int64_t seed, int64_t leaf_volume,
                              const Dictionary &fields, const Dictionary &samples, const PackedFloat64Array &trails);
    double habitat_noise(Vector2i point, int64_t salt, int64_t period, int64_t seed);
    static PackedVector2Array room_bounce(const PackedInt32Array &links, const PackedVector2Array &sources,
                                         const PackedByteArray &covered, int64_t steps, int64_t outside);
    static PackedByteArray roof_shelter(PackedByteArray pixels, const Array &boxes);
    PackedInt32Array habitat_sites(Vector2i base, int64_t salt, int64_t halo, int64_t nest_period,
                                    const PackedInt32Array &tiles, const PackedInt32Array &plants,
                                    const PackedByteArray &kinds, const PackedByteArray &coast, const PackedByteArray &pools,
                                    const PackedByteArray &banks, const PackedByteArray &bodies);
    PackedByteArray habitat_texture(Vector2i origin, const PackedByteArray &kinds,
                                   const PackedVector2Array &slopes, const Array &coverage, bool compact);
    Dictionary overview_raster(Vector2i origin, Vector2i size, int64_t stride,
                               const Array &known, const Dictionary &chunks, const Array &ownerships,
                               const PackedFloat32Array &heights, bool procedural);
    Dictionary overview_shores(Vector2i size, const PackedByteArray &land, const PackedByteArray &ocean);
    Dictionary vegetation_proposals(const Dictionary &source, const Array &noise,
                                    const Array &chunks, const PackedByteArray &supports);
    Dictionary plant_woodland(const Dictionary &source, const PackedInt32Array &cells,
                             const PackedInt32Array &tiles, const PackedByteArray &mature);
    Dictionary soil_fields(int64_t side, const PackedByteArray &land, const PackedByteArray &ocean,
                           const PackedInt32Array &ids, const PackedFloat32Array &reaches, const Array &noise);
    PackedInt32Array mud_patches(int64_t side, const PackedByteArray &land, const PackedInt32Array &ids,
                                 const PackedFloat64Array &moisture, const PackedFloat64Array &limits,
                                 Vector2i center, int64_t clearing, int64_t minimum);
    static PackedColorArray overview_ground(const PackedInt32Array &terrain, const PackedByteArray &kinds,
                                            const PackedVector4Array &relief, const PackedColorArray &palette, double ground_scale);
    static Dictionary overview_canopy(const Dictionary &base, const Array &roots, double scale);
    Dictionary overview_stand(const Dictionary &source, const Array &noise, const PackedColorArray &palette);
    Dictionary overview_preview(Vector2i origin, Vector2i size, int64_t stride, int64_t seed,
                                const Array &regions, const Dictionary &settings, double tree_scale);
    PackedByteArray overview_region(const Dictionary &region, int64_t stride);
    PackedByteArray overview_contours(Vector2i size, const PackedByteArray &rgba, Vector2i corner,
                                      int64_t stride, int64_t divisions, int64_t seed, const Array &regions, double complexity);
};

// Worker-local CPU buffers. No RenderingServer objects or scene resources are
// touched until the finished packed arrays are installed by the main thread.
class ChunkMeshBuffer : public RefCounted {
    GDCLASS(ChunkMeshBuffer, RefCounted)
    Vector2 texture_size;
    std::vector<Vector2> vertices, uvs;
    std::vector<float> bounds, motion;
    std::vector<int32_t> indices;

  protected:
    static void _bind_methods();

  public:
    void configure(Vector2 size);
    static PackedFloat32Array grass_instances(Vector2i origin, int64_t seed, double climate_height,
                                              const PackedFloat64Array &fields, const Array &masks);
    static Dictionary tree_shadow_instances(const Array &chunks, const PackedVector3Array &origins,
                                            const PackedVector3Array &extents, Rect2 view, Vector2 slope);
    static Array visible_instances(const PackedFloat32Array &buffer, Rect2 rect, const PackedInt32Array &previous);
    static PackedInt32Array quad_indices(int64_t vertex_count);
    static bool upright_instances(const PackedFloat32Array &buffer, double scale, bool allow_height_offset);
    static PackedInt32Array facing_triangles(const Array &surface, Vector3 toward, double cutoff);
    void quad(Rect2 rect, Rect2 texture_rect, Vector4 animation, Rect2 full_region);
    static Array overview_surface(const Dictionary &chunks, Vector2i coords, int64_t finite_size,
                                  const PackedByteArray &materials, const Dictionary &regions, const Ref<Image> &ink,
                                  const Ref<Image> &mask, Color water, Color grass);
    Array terrain(const PackedInt32Array &tiles, const PackedByteArray &profiles,
                 const PackedByteArray &materials, const PackedByteArray &land,
                 const Dictionary &regions, Vector2i origin, Vector2i size, Vector2i phase, const Dictionary &grass_masks,
                 const PackedInt32Array &uniform_keys);
    Array finish() const;
};
} // namespace godot
