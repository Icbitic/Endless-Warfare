#include "extension.hpp"
#include "coordinate_hash.hpp"
#include "content_rules.hpp"
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <algorithm>
#include <array>
#include <cmath>

using namespace godot;
namespace {
constexpr double ground_scale = 1.2207745888, height_scale = 1.7434467956;
template<class Packed, class T> Packed packed(const std::vector<T> &values) {
    Packed result;
    result.resize(values.size());
    if (!values.empty()) std::copy(values.begin(), values.end(), result.ptrw());
    return result;
}
} // namespace

void ChunkMeshBuffer::_bind_methods() {
    ClassDB::bind_static_method("ChunkMeshBuffer", D_METHOD("grass_instances", "origin", "seed", "climate_height", "fields", "masks"),
                                &ChunkMeshBuffer::grass_instances);
    ClassDB::bind_static_method("ChunkMeshBuffer", D_METHOD("visible_instances", "buffer", "rect", "previous"),
                                &ChunkMeshBuffer::visible_instances);
    ClassDB::bind_static_method("ChunkMeshBuffer", D_METHOD("quad_indices", "vertex_count"), &ChunkMeshBuffer::quad_indices);
    ClassDB::bind_static_method("ChunkMeshBuffer", D_METHOD("upright_instances", "buffer", "scale", "allow_height_offset"),
                                &ChunkMeshBuffer::upright_instances);
    ClassDB::bind_static_method("ChunkMeshBuffer", D_METHOD("tree_shadow_instances", "chunks", "origins", "extents", "view", "slope"),
                                &ChunkMeshBuffer::tree_shadow_instances);
    ClassDB::bind_static_method("ChunkMeshBuffer", D_METHOD("facing_triangles", "surface", "toward", "cutoff"),
                                &ChunkMeshBuffer::facing_triangles);
    ClassDB::bind_static_method("ChunkMeshBuffer", D_METHOD("overview_surface", "chunks", "coords", "finite_size", "materials",
                                "regions", "ink", "mask", "water", "grass"), &ChunkMeshBuffer::overview_surface);
    ClassDB::bind_method(D_METHOD("configure", "size"), &ChunkMeshBuffer::configure);
    ClassDB::bind_method(D_METHOD("quad", "rect", "texture_rect", "animation", "full_region"),
                         &ChunkMeshBuffer::quad, DEFVAL(Vector4()), DEFVAL(Rect2()));
    ClassDB::bind_method(D_METHOD("finish"), &ChunkMeshBuffer::finish);
    ClassDB::bind_method(D_METHOD("terrain", "tiles", "profiles", "materials", "land", "regions", "origin", "size", "phase", "grass_masks", "uniform_keys"),
                         &ChunkMeshBuffer::terrain, DEFVAL(PackedInt32Array()));
}

// Clip one batch that straddles the view. Return ordered source indices and
// only prepare an upload when this edge has actually crossed a new root.
Array ChunkMeshBuffer::visible_instances(const PackedFloat32Array &buffer, Rect2 rect, const PackedInt32Array &previous) {
    constexpr int stride = 16; // Transform3D, custom data
    if (buffer.size() % stride) return {};
    const float *src = buffer.ptr();
    std::vector<int32_t> slots;
    slots.reserve(buffer.size() / stride);
    for (int64_t offset = 0; offset < buffer.size(); offset += stride) {
        Vector2 root(src[offset + 3], src[offset + 11] / ground_scale);
        if (rect.has_point(root)) slots.push_back(offset / stride);
    }
    if (slots.empty()) return {};
    if (slots.size() == size_t(previous.size()) && std::equal(slots.begin(), slots.end(), previous.ptr()))
        return Array::make(previous);
    PackedFloat32Array upload;
    upload.resize(buffer.size());
    float *dst = upload.ptrw();
    for (int32_t slot : slots) dst = std::copy_n(src + int64_t(slot) * stride, stride, dst);
    std::fill(dst, upload.ptrw() + upload.size(), 0.0f);
    return Array::make(packed<PackedInt32Array>(slots), upload);
}

// Painted rows, individual texels and analytic casters all use the
// same four contiguous corners. Write one index stream per surface.
PackedInt32Array ChunkMeshBuffer::quad_indices(int64_t vertex_count) {
    ERR_FAIL_COND_V(vertex_count < 0 || vertex_count > INT32_MAX || vertex_count % 4, PackedInt32Array());
    PackedInt32Array indices;
    ERR_FAIL_COND_V(indices.resize(vertex_count / 4 * 6) != OK, PackedInt32Array());
    int32_t *out = indices.ptrw();
    for (int32_t i = 0; i < vertex_count; i += 4) {
        for (int corner : {0, 1, 2, 0, 2, 3}) *out++ = i + corner;
    }
    return indices;
}

bool ChunkMeshBuffer::upright_instances(const PackedFloat32Array &buffer, double scale, bool allow_height_offset) {
    // Transform3D plus custom data. Shadow-only casters permit a different
    // uniform scale per instance; painted batches request a specific scale.
    constexpr int stride = 16;
    if (buffer.size() % stride != 0) return false;
    const float *p = buffer.ptr();
    for (int64_t i = 0; i < buffer.size(); i += stride, p += stride) {
        if (!(p[0] > 0) || (scale > 0 && p[0] != scale) || p[0] != p[5] || p[0] != p[10] ||
            p[1] != 0 || p[2] != 0 || p[4] != 0 || p[6] != 0 || p[8] != 0 || p[9] != 0 ||
            (!allow_height_offset && p[7] != 0)) return false;
    }
    return true;
}

// Preserve the per-tree model matrix while grouping repeated shadow meshes
// across chunks. Cull the roots against the receiver window swept sunward.
Dictionary ChunkMeshBuffer::tree_shadow_instances(const Array &chunks, const PackedVector3Array &origins,
                                                 const PackedVector3Array &extents, Rect2 view, Vector2 slope) {
    constexpr int stride = 16; // Transform3D, custom data
    if (chunks.size() != origins.size()) return {};
    const auto end = view.get_end();
    std::vector<std::vector<float>> selected(extents.size());
    for (int i = 0; i < chunks.size(); ++i) {
        const Dictionary parts = chunks[i];
        const Vector3 origin = origins[i];
        for (const Variant &key : parts.keys()) {
            const int index = key;
            const PackedFloat32Array instances = parts[key];
            if (index < 0 || index >= extents.size() || instances.size() % stride) return {};
            auto &group = selected[index];
            const Vector3 extent = extents[index];
            const float *data = instances.ptr();
            for (int64_t offset = 0; offset < instances.size(); offset += stride) {
                const float *src = data + offset;
                const float x = origin.x + src[3], z = origin.z + src[11];
                if (slope.is_finite()) {
                    // These are upright, uniformly scaled roots. Keep both
                    // the ground footprint and the highest projected tip.
                    const Vector3 radius = extent * src[0];
                    const Vector2 shift = slope * radius.y;
                    const float y = z / ground_scale;
                    if (x < view.position.x - radius.x + std::min(0.f, shift.x) ||
                        x > end.x + radius.x + std::max(0.f, shift.x) ||
                        y < view.position.y - radius.z + std::min(0.f, shift.y) ||
                        y > end.y + radius.z + std::max(0.f, shift.y)) continue;
                }
                group.insert(group.end(), src, src + stride);
                auto *dst = group.data() + group.size() - stride;
                dst[3] = x;
                dst[7] += origin.y;
                dst[11] = z;
            }
        }
    }
    Dictionary result;
    for (int i = 0; i < extents.size(); ++i)
        if (!selected[i].empty()) result[i] = packed<PackedFloat32Array>(selected[i]);
    return result;
}

PackedInt32Array ChunkMeshBuffer::facing_triangles(const Array &surface, Vector3 toward, double cutoff) {
    if (surface.size() != Mesh::ARRAY_MAX) return {};
    const PackedVector3Array points = surface[Mesh::ARRAY_VERTEX], normals = surface[Mesh::ARRAY_NORMAL];
    const PackedInt32Array indices = surface[Mesh::ARRAY_INDEX];
    if (points.size() != normals.size() || indices.size() % 3 != 0) return {};
    const auto *p = points.ptr(), *n = normals.ptr();
    const auto *faces = indices.ptr();
    PackedInt32Array visible;
    visible.resize(indices.size());
    auto *out = visible.ptrw();
    int64_t count = 0;
    for (int64_t i = 0; i < indices.size(); i += 3) {
        const uint32_t a = faces[i], b = faces[i+1], c = faces[i+2];
        if (std::max({a,b,c}) >= points.size()) return {};
        // Adjacent longitude samples coincide at the poles of a lobe.
        // Fused multiply-add can otherwise normalize roundoff into a face.
        if (p[a] == p[b] || p[b] == p[c] || p[c] == p[a]) continue;
        Vector3 outward = (p[b] - p[a]).cross(p[c] - p[a]).normalized();
        if (outward.dot(n[a] + n[b] + n[c]) < 0) outward = -outward;
        // Keep original indices and winding. The extra angular margin lets
        // the light move within its cone without exposing an omitted face.
        if (outward == Vector3() || outward.dot(toward) < cutoff) continue;
        out[count++] = a;
        out[count++] = b;
        out[count++] = c;
    }
    visible.resize(count);
    return visible;
}

void ChunkMeshBuffer::configure(Vector2 size) {
    texture_size = size;
    vertices.clear(); uvs.clear(); bounds.clear(); motion.clear(); indices.clear();
    vertices.reserve(8192); uvs.reserve(8192); bounds.reserve(32768); motion.reserve(32768); indices.reserve(12288);
}

void ChunkMeshBuffer::quad(Rect2 rect, Rect2 texture_rect, Vector4 animation, Rect2 full_region) {
    ERR_FAIL_COND(texture_size.x <= 0 || texture_size.y <= 0 || vertices.size() >= 262144);
    const int first = vertices.size();
    const Rect2 uv(texture_rect.position / texture_size, texture_rect.size / texture_size);
    const Rect2 region = full_region.has_area() ? full_region : texture_rect;
    const Rect2 clamp(region.position / texture_size, region.size / texture_size);
    vertices.insert(vertices.end(), {rect.position, Vector2(rect.get_end().x, rect.position.y), rect.get_end(), Vector2(rect.position.x, rect.get_end().y)});
    uvs.insert(uvs.end(), {uv.position, Vector2(uv.get_end().x, uv.position.y), uv.get_end(), Vector2(uv.position.x, uv.get_end().y)});
    for (int i = 0; i < 4; ++i) {
        bounds.insert(bounds.end(), {clamp.position.x, clamp.position.y, clamp.get_end().x, clamp.get_end().y});
        motion.insert(motion.end(), {animation.x, animation.y, animation.z, animation.w});
    }
    indices.insert(indices.end(), {first, first + 1, first + 2, first, first + 2, first + 3});
}

// The broadest blades still break up ground shadows below one pixel per
// fine strand. Put them first, then scatter the rest by their existing
// appearance hash so a shorter instance prefix still covers the whole patch.
PackedFloat32Array ChunkMeshBuffer::grass_instances(Vector2i origin, int64_t seed, double climate_height,
                                                    const PackedFloat64Array &fields, const Array &masks) {
    constexpr int side = 32, mask_side = side + 1, pixels = 16;
    ERR_FAIL_COND_V(!(climate_height >= 0.0) || fields.size() != side * side * 3 || masks.size() != mask_side * mask_side, {});
    std::array<PackedByteArray, mask_side * mask_side> grass;
    std::array<const uint8_t *, mask_side * mask_side> ink;
    for (int i = 0; i < masks.size(); ++i) {
        grass[i] = masks[i];
        ERR_FAIL_COND_V(grass[i].size() != pixels * pixels, {});
        ink[i] = grass[i].ptr();
    }
    const auto meadow = [&](int u, int v) {
        return ink[(v / pixels) * mask_side + u / pixels][(v % pixels) * pixels + u % pixels] != 0;
    };

    std::array<std::vector<float>, 17> bands;
    int floats = 0;
    const double *cell = fields.ptr();
    for (int y = 0; y < side; ++y) for (int x = 0; x < side; ++x, cell += 3) {
        if (cell[0] <= 0.0) continue;
        const double patch = cell[1], cover = cell[2];
        if (!(cover >= 0.0 && cover <= 1.0)) continue;
        const double density = cell[0] * (0.18 + cover * 0.72) * 0.80;
        for (int point = 0; point < 8; ++point) {
            const uint64_t salt = uint64_t(seed) + point;
            const uint32_t key = ew::coordinate_hash(origin.x + x, origin.y + y, salt);
            const double chance = double(key & 65535) / 65535.0;
            if (chance > density) continue;
            const double px = x * 8.0 + ((point & 3) + 0.5) * 2.0 + (double((key >> 16) & 31) / 31.0 - 0.5) * 1.4;
            const double py = y * 8.0 + ((point >> 2) + 0.5) * 4.0 + (double((key >> 21) & 31) / 31.0 - 0.5) * 2.8;
            // The four-corner terrain stencil starts half a cell before the chunk.
            const int u = int((px + 4) * 2), v = int((py + 4) * 2);
            if (!meadow(u, v)) continue;

            // The probability gate must not bias the poses of surviving blades.
            const uint32_t appearance = ew::coordinate_hash(origin.x + x, origin.y + y, salt + 36571);
            const bool thin = ((appearance >> 16) & 7) != 0;
            const double stature = double((appearance >> 20) & 255) / 255.0;
            const double tall = ((appearance >> 8) & 31) == 0 ? cover : 0.0;
            const double rise = (1.1 + cover * 2.2 + stature * 0.35 + tall * 1.8) * climate_height;
            const double height = rise * height_scale;
            const double width = thin ? 1.05 + stature * 0.35 : 2.0 + cover;
            // A root on grass can still paint a tall green stripe over sand.
            // Fit the projected blade to the same native terrain stencil once
            // when planting. Allow two pixels for the tip to bend in the wind.
            const int half = int(std::ceil(width));
            const int top = int(std::max(0.0, v - std::ceil(2 * rise)));
            if (!meadow(u - half, v) || !meadow(u + half, v) ||
                !meadow(u - half, top) || !meadow(u, top) || !meadow(u + half + 2, top)) continue;
            auto &instances = bands[thin ? 1 + (appearance >> 27) : 0];
            floats += 16;
            instances.insert(instances.end(), {
                float(width), 0, 0, float(px), 0, float(height), 0, 0.08f, 0, 0, float(ground_scale), float(py * ground_scale),
                float(chance), float(patch), float(appearance & 65535) / 65536.0f, float(thin)});
        }
    }
    PackedFloat32Array buffer;
    buffer.resize(floats);
    float *out = buffer.ptrw();
    for (auto &band : bands) out = std::copy(band.begin(), band.end(), out);
    return buffer;
}

// Keep the map and the near mesh on the same variant, even at negative coordinates.
static int terrain_variant(int x, int y, int count) {
    if (count == 1) return 0;
    int64_t value = (int64_t(x) ^ (int64_t(y) * 65537)) & 0x7fffffff;
    for (int i = 0; i < 2; ++i) value = ((value ^ (value >> 16)) * 0x45d9f3b) & 0x7fffffff;
    return int((value ^ (value >> 16)) % count);
}

// Classify the 34x34 neighbourhood once. Finite islands omit chunks of
// open sea. A missing chunk in a streamed world is still unknown.
Array ChunkMeshBuffer::overview_surface(const Dictionary &chunks, Vector2i coords, int64_t finite_size,
        const PackedByteArray &materials, const Dictionary &regions, const Ref<Image> &ink,
        const Ref<Image> &mask, Color water, Color grass) {
    ERR_FAIL_COND_V(ink.is_null() || mask.is_null() || ink->get_size() != mask->get_size(), {});
    constexpr int pond_id = 1; // WorldTypes.WaterBody.POND
    std::array<int, 34 * 34> field;
    field.fill(-1);
    const Vector2i origin = coords * 32;
    PackedByteArray bodies;
    for (int cy = -1; cy <= 1; ++cy) for (int cx = -1; cx <= 1; ++cx) {
        const Dictionary chunk = chunks.get(coords + Vector2i(cx, cy), Dictionary());
        if (chunk.is_empty() && finite_size <= 0) continue;
        const PackedInt32Array tiles = chunk.get("terrain", PackedInt32Array());
        ERR_FAIL_COND_V(!chunk.is_empty() && tiles.size() != 1024, {});
        if (!cx && !cy) bodies = chunk.get("water_bodies", PackedByteArray());
        const int left = std::max(-1, cx * 32), right = std::min(33, cx * 32 + 32);
        const int top = std::max(-1, cy * 32), bottom = std::min(33, cy * 32 + 32);
        for (int y = top; y < bottom; ++y) for (int x = left; x < right; ++x) {
            const Vector2i p = origin + Vector2i(x, y);
            if (finite_size > 0 && (p.x < 0 || p.y < 0 || p.x >= finite_size || p.y >= finite_size)) continue;
            const int tile = tiles.is_empty() ? int(ew::Tile::WATER) : tiles[(y - cy * 32) * 32 + x - cx * 32];
            if (tile >= 0) field[(y + 1) * 34 + x + 1] = tile < materials.size() ? materials[tile] : 0;
        }
    }
    ERR_FAIL_COND_V(!bodies.is_empty() && bodies.size() != 1024, {});

    // Sample four quadrants of the authored 8px tile. Tiles straddle cell
    // centres, so the pond flag comes from the destination, not the NW corner.
    auto colour = Image::create_empty(64, 64, false, Image::FORMAT_RGBA8);
    auto channels = Image::create_empty(64, 64, false, Image::FORMAT_RGBA8);
    for (int y = 0; y < 33; ++y) for (int x = 0; x < 33; ++x) {
        const int i = y * 34 + x;
        const int nw = field[i], ne = field[i + 1], sw = field[i + 34], se = field[i + 35];
        if (nw < 0 || ne < 0 || sw < 0 || se < 0) continue;
        const int key = nw | (ne << 3) | (sw << 6) | (se << 9);
        const Array options = regions[key];
        ERR_FAIL_COND_V(options.is_empty(), {});
        const Rect2 region = options[terrain_variant(origin.x + x - 1, origin.y + y - 1, options.size())];
        for (int dy = 0; dy < 2; ++dy) for (int dx = 0; dx < 2; ++dx) {
            const int u = 2 * x + dx - 1, v = 2 * y + dy - 1;
            if (u < 0 || u >= 64 || v < 0 || v >= 64) continue;
            const int sx = int(region.position.x) + 4 * dx + 2, sy = int(region.position.y) + 4 * dy + 2;
            const Color paint = ink->get_pixel(sx, sy), weights = mask->get_pixel(sx, sy);
            const bool wet = paint.is_equal_approx(water);
            const bool pond = wet && !bodies.is_empty() && bodies[(v / 2) * 32 + u / 2] == pond_id;
            const bool habitat = (weights.r > .5 || weights.g > .1) && weights.a < .01;
            colour->set_pixel(u, v, weights.r > .5 ? grass : paint);
            channels->set_pixel(u, v, Color(wet, pond, habitat, 1));
        }
    }
    return Array::make(colour->get_data(), channels->get_data());
}

Array ChunkMeshBuffer::terrain(const PackedInt32Array &tiles, const PackedByteArray &profiles,
        const PackedByteArray &materials, const PackedByteArray &land,
        const Dictionary &regions, Vector2i origin, Vector2i size, Vector2i phase, const Dictionary &grass_masks,
        const PackedInt32Array &uniform_keys) {
    ERR_FAIL_COND_V(tiles.size() != 34 * 34 || profiles.size() != 34 * 34 || materials.size() != land.size() ||
                  size.x < 1 || size.y < 1 || size.x > 256 || size.y > 256, {});
    // Copy the immutable authored lookup once. The per-corner loop then needs
    // no GDScript calls or locks on the shared visual-library object.
    std::array<std::vector<Rect2>, 4096> choices;
    for (const Variant &value : regions.keys()) {
        const int key = value;
        ERR_FAIL_COND_V(key < 0 || key >= int(choices.size()), {});
        const Array options = regions[value];
        for (const Variant &option : options) choices[key].push_back(option);
    }
    std::array<bool, 4096> uniform{};
    for (const int key : uniform_keys) {
        ERR_FAIL_COND_V(key < 0 || key >= int(uniform.size()), {});
        uniform[key] = true;
    }
    Array masks;
    if (!grass_masks.is_empty()) masks.resize(33 * 33);
    const Rect2 bounds{Vector2(), Vector2(size)};
    struct Tile { Rect2 region; int key = -1, corners = 0; };
    std::array<Tile, 33 * 33> grid;
    for (int y = -1; y < 32; ++y) for (int x = -1; x < 32; ++x) {
        const Rect2 rect(x * 8 + 4, y * 8 + 4, 8, 8);
        const Rect2 clipped = rect.intersection(bounds);
        if (!clipped.has_area() && masks.is_empty()) continue;
        const int index = (y + 1) * 34 + x + 1;
        int key = 0, corners = 0;
        for (int bit = 0; bit < 4; ++bit) {
            const int i = index + (bit % 2) + (bit / 2) * 34, tile = tiles[i];
            const bool valid = tile >= 0 && tile < materials.size();
            int material = valid ? materials[tile] : 0;
            if (material == 1 || material == 2) material += profiles[i] ? 3 : 0;
            else if (material != 3) material = 0;
            key |= material << (bit * 3);
            corners |= int(valid && land[tile]) << bit;
        }
        const auto &options = choices[key];
        ERR_FAIL_COND_V(options.empty(), {});
        const Rect2 region = options[terrain_variant(origin.x + x, origin.y + y, options.size())];
        // Select the four-corner atlas variant once for the ground and its grass.
        if (!masks.is_empty()) masks[(y + 1) * 33 + x + 1] = grass_masks[region];
        if (clipped.has_area()) grid[(y + 1) * 33 + x + 1] = {region, key, corners};
    }
    // Water, meadow and mud interiors have constant ink and receiver masks.
    // Coalesce adjacent matching tiles. Grass still consumes the original
    // per-cell masks above. Sand and every mixed bank keep their authored UVs.
    for (int y = 0; y < 33; ++y) for (int x = 0; x < 33; ++x) {
        const int i = y * 33 + x;
        const auto &[region, key, corners] = grid[i];
        if (key < 0) continue;
        const Rect2 rect(x * 8 - 4, y * 8 - 4, 8, 8);
        if (uniform[key]) {
            int w = 1, h = 1;
            while (x + w < 33 && grid[i + w].key == key) ++w;
            while (y + h < 33) {
                auto row = grid.begin() + i + h * 33;
                if (!std::all_of(row, row + w, [match = key](const Tile &t) { return t.key == match; })) break;
                for (int j = 0; j < w; ++j) row[j].key = -1;
                ++h;
            }
            if (w > 1 || h > 1) {
                const Rect2 patch(rect.position, Vector2(w * 8, h * 8));
                quad(patch.intersection(bounds), region, Vector4(phase.x, phase.y, -1, corners ? 3 : 1), region);
                x += w - 1;
                continue;
            }
        }
        const Rect2 clipped = rect.intersection(bounds);
        const Vector2 texels_per_unit = region.size / rect.size;
        const Rect2 texture(region.position + (clipped.position - rect.position) * texels_per_unit, clipped.size * texels_per_unit);
        const Vector2 animation = (rect.position + Vector2(phase)).posmod(65536.0);
        quad(clipped, texture, Vector4(animation.x, animation.y, 0, corners == 0 ? 1 : (corners == 15 ? 3 : 2)), region);
    }
    return masks;
}

Array ChunkMeshBuffer::finish() const {
    if (vertices.empty()) return {};
    Array arrays;
    arrays.resize(Mesh::ARRAY_MAX);
    arrays[Mesh::ARRAY_VERTEX] = packed<PackedVector2Array>(vertices);
    arrays[Mesh::ARRAY_TEX_UV] = packed<PackedVector2Array>(uvs);
    arrays[Mesh::ARRAY_CUSTOM0] = packed<PackedFloat32Array>(bounds);
    arrays[Mesh::ARRAY_CUSTOM1] = packed<PackedFloat32Array>(motion);
    arrays[Mesh::ARRAY_INDEX] = packed<PackedInt32Array>(indices);
    return arrays;
}

PackedByteArray TerrainKernel::stamp_masks(int64_t size, const Array &masks, const PackedInt32Array &stamps) {
    // Sparse R8 templates encode (relative byte offset << 8) | strength.
    // Each stamp is a template index and atlas offset. Max blending stays
    // bounded for dense overlaps; immutable inputs are safe on mesh workers.
    if (size <= 0 || size > 16 * 1024 * 1024 || stamps.size() % 2 || stamps.size() > 1048576) return {};
    PackedByteArray result;
    result.resize(size);
    uint8_t *target = result.ptrw();
    std::fill_n(target, size, uint8_t(0));
    const int32_t *stamp = stamps.ptr();
    for (int64_t i = 0; i < stamps.size(); i += 2) {
        if (stamp[i] < 0 || stamp[i] >= masks.size() || stamp[i + 1] < 0 || stamp[i + 1] >= size) return {};
        if (masks[stamp[i]].get_type() != Variant::PACKED_INT32_ARRAY) return {};
        const PackedInt32Array mask = masks[stamp[i]];
        const int32_t *values = mask.ptr();
        for (int64_t j = 0; j < mask.size(); ++j) {
            if (values[j] < 0) return {};
            const int64_t offset = int64_t(stamp[i + 1]) + (values[j] >> 8);
            if (offset >= size) return {};
            target[offset] = std::max(target[offset], uint8_t(values[j] & 255));
        }
    }
    return result;
}

Array TerrainKernel::project_mesh(const Array &source, int64_t mode) {
    if (source.is_empty()) return {};
    if (source.size() != Mesh::ARRAY_MAX || mode < 0 || mode > 2) return {};
    const PackedVector2Array input = source[Mesh::ARRAY_VERTEX];
    const PackedFloat32Array bounds = source[Mesh::ARRAY_CUSTOM0], motion = source[Mesh::ARRAY_CUSTOM1];
    const PackedVector2Array uv = source[Mesh::ARRAY_TEX_UV];
    if (input.size() > 262144 || input.size() % 4 || bounds.size() != input.size() * 4 ||
        motion.size() != input.size() * 4 || uv.size() != input.size()) return {};
    if (mode == 2) {
        std::vector<Vector3> vertices, normals;
        std::vector<Vector2> uvs;
        std::vector<float> atlas_bounds, phases;
        std::vector<int32_t> indices;
        for (int first = 0; first < input.size(); first += 4) {
            const float kind = motion[first * 4 + 3];
            if (kind != 6 && kind != 7 && kind != 12) continue;
            const int offset = vertices.size();
            const float root = kind == 6 ? motion[first * 4 + 1] : input[first + 2].y;
            for (int i = first; i < first + 4; ++i) {
                vertices.emplace_back(input[i].x, kind == 12 ? .10 : (root - input[i].y) * height_scale,
                                      kind == 12 ? input[i].y * ground_scale : root * ground_scale);
                normals.emplace_back(0, 1, 0);
                uvs.push_back(uv[i]);
                for (int c = 0; c < 4; ++c) { atlas_bounds.push_back(bounds[i * 4 + c]); phases.push_back(motion[i * 4 + c]); }
            }
            indices.insert(indices.end(), {offset, offset + 1, offset + 2, offset, offset + 2, offset + 3});
        }
        if (vertices.empty()) return {};
        Array result;
        result.resize(Mesh::ARRAY_MAX);
        result[Mesh::ARRAY_VERTEX] = packed<PackedVector3Array>(vertices);
        result[Mesh::ARRAY_NORMAL] = packed<PackedVector3Array>(normals);
        result[Mesh::ARRAY_TEX_UV] = packed<PackedVector2Array>(uvs);
        result[Mesh::ARRAY_CUSTOM0] = packed<PackedFloat32Array>(atlas_bounds);
        result[Mesh::ARRAY_CUSTOM1] = packed<PackedFloat32Array>(phases);
        result[Mesh::ARRAY_INDEX] = packed<PackedInt32Array>(indices);
        return result;
    }
    PackedVector3Array vertices, normals;
    vertices.resize(input.size()); normals.resize(input.size());
    for (int i = 0; i < input.size(); ++i) {
        if (mode == 0) {
            double height = 0;
            const float kind = motion[i * 4 + 3];
            if (kind == 6) {
                // Fences stand at their complete sprite foot. Flattening them
                // into the ground lets raised grass paint over the top rails.
                // The foot comes from the unclipped quad, including at seams.
                const double root = motion[i * 4 + 1];
                vertices[i] = Vector3(input[i].x, (root - input[i].y) * height_scale,
                                      root * ground_scale);
                normals[i] = Vector3(0, 1, 0);
                continue;
            }
            if (kind == 9 || kind == 12) height = .06;
            else if (kind == 10) height = .12;
            else if (kind == 7) height = .24;
            else if (kind == 11) height = .03;
            vertices[i] = Vector3(input[i].x, height, input[i].y * ground_scale);
        } else {
            // Same uncut local foot as fences, independent of the atlas or world origin.
            const double root = motion[i * 4 + 1];
            vertices[i] = Vector3(input[i].x, (root - input[i].y) * height_scale, root * ground_scale);
        }
        normals[i] = Vector3(0, 1, 0);
    }
    Array arrays = source.duplicate();
    arrays[Mesh::ARRAY_VERTEX] = vertices;
    arrays[Mesh::ARRAY_NORMAL] = normals;
    return arrays;
}
