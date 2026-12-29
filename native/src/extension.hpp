#pragma once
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
class RenderKernel : public RefCounted {
    GDCLASS(RenderKernel, RefCounted)
  protected:
    static void _bind_methods();

  public:
    Dictionary water_fields(Vector2i coords, const Array &chunks, const PackedFloat32Array &survey);
    PackedByteArray seabed_tiles(const PackedByteArray &surface, const PackedFloat32Array &heights,
                                const PackedByteArray &ponds);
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
                               const Array &known, const Dictionary &chunks, const PackedByteArray &bins,
                               const PackedFloat32Array &heights, bool streamed);
    Dictionary map_fields(Rect2i area, int64_t stride, const Dictionary &pages);
    static PackedColorArray overview_ground(const PackedInt32Array &terrain, const PackedByteArray &kinds,
                                            const PackedVector4Array &relief, const PackedColorArray &palette, double ground_scale);
    static Dictionary overview_canopy(const Dictionary &base, const Array &roots, double scale);
    PackedByteArray overview_contours(Vector2i size, const PackedFloat32Array &heights);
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
