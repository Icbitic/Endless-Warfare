#include "extension.hpp"
#include <godot_cpp/variant/aabb.hpp>
#include <godot_cpp/variant/transform2d.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <tuple>

using namespace godot;
namespace {
constexpr int chunk_side = 32;
struct Lobe {
    Transform3D inverse;
    AABB bounds;
};
struct Crown {
    Vector3i cell;
    int layer;
    Transform3D transform;
    AABB bounds;
    std::vector<Lobe> lobes;
};
} // namespace

// Only nearby volumes hidden by the receiver's self-shadow exit need
// explicit rays. Compile each lobe just once, even in overlapping canopies.
Dictionary TerrainKernel::canopy_field(const Dictionary &roots, Vector2i origin, Vector2i halo,
                                       const PackedInt32Array &layers, double margin, int64_t width) {
    if (halo.x < 0 || halo.y < 0 || halo.x > chunk_side || halo.y > chunk_side ||
        width <= 0 || width > 4096 || margin < 0 || !std::isfinite(margin)) return {};
    const Rect2i area(-halo, Vector2i(chunk_side, chunk_side) + halo * 2);
    const Rect2i interior(Vector2i(), Vector2i(chunk_side, chunk_side));
    const AABB unit(Vector3(-1, -1, -1), Vector3(2, 2, 2));
    std::vector<std::vector<Crown>> rows(area.size.y);
    const Array keys = roots.keys();
    for (int i = 0, n = keys.size(); i < n; ++i) {
        const Vector3i key = keys[i];
        const Vector2i cell = Vector2i(key.x, key.y) - origin;
        if (!area.has_point(cell)) continue;
        const Dictionary placement = roots[key];
        const Dictionary variant = placement["variant"];
        const Dictionary shape = variant["neighbour"];
        const Array ellipsoids = shape["ellipsoids"];
        Crown crown;
        crown.cell = Vector3i(cell.x, cell.y, key.z);
        crown.layer = layers.find(key.z);
        if (crown.layer < 0) continue;
        crown.transform = placement["transform"];
        crown.bounds = crown.transform.xform(AABB(shape["bounds"]));
        crown.lobes.reserve(ellipsoids.size());
        for (int j = 0, count = ellipsoids.size(); j < count; ++j) {
            const Transform3D pose = crown.transform * Transform3D(ellipsoids[j]);
            crown.lobes.push_back({pose.affine_inverse(), pose.xform(unit)});
        }
        rows[cell.y + halo.y].push_back(std::move(crown));
    }

    // Preserve both orders: atlas spans use logical layers, and the volumes
    // within a span use the preset layer list. Chunk insertion order is irrelevant.
    std::vector<const Crown *> owned;
    for (auto &row : rows) {
        std::sort(row.begin(), row.end(), [](const Crown &a, const Crown &b) {
            return std::tie(a.cell.x, a.layer) < std::tie(b.cell.x, b.layer);
        });
        for (const auto &c : row)
            if (interior.has_point(Vector2i(c.cell.x, c.cell.y))) owned.push_back(&c);
    }
    std::sort(owned.begin(), owned.end(), [](const Crown *a, const Crown *b) {
        return std::tie(a->cell.y, a->cell.x, a->cell.z) < std::tie(b->cell.y, b->cell.x, b->cell.z);
    });

    Dictionary spans;
    std::vector<float> field;
    for (const auto *receiver : owned) {
        const auto cell = receiver->cell;
        const auto bounds = receiver->bounds.grow(margin * receiver->transform.basis.get_column(0).length());
        const int start = int(field.size() / 4);
        for (int y = cell.y; y <= cell.y + 2 * halo.y; ++y) {
            const auto &row = rows[y];
            auto first = std::lower_bound(row.begin(), row.end(), cell.x - halo.x,
                                         [](const Crown &c, int x) { return c.cell.x < x; });
            for (auto it = first; it != row.end() && it->cell.x <= cell.x + halo.x; ++it) {
                if (&*it == receiver || !bounds.intersects(it->bounds)) continue;
                for (const auto &lobe : it->lobes) {
                    if (!bounds.intersects(lobe.bounds)) continue;
                    const auto relative = lobe.inverse * receiver->transform;
                    for (int axis = 0; axis < 3; ++axis) {
                        const auto &r = relative.basis[axis];
                        field.insert(field.end(), {r.x, r.y, r.z, relative.origin[axis]});
                    }
                }
            }
        }
        if (field.size() > size_t(width) * 4 * 16384) return {};
        int count = (int(field.size() / 4) - start) / 3;
        if (count) spans[cell] = Vector2i(start, count);
    }
    const int height = (field.size() + width * 4 - 1) / (width * 4);
    PackedByteArray bytes;
    bytes.resize(width * height * 4 * sizeof(float));
    if (!field.empty()) std::memcpy(bytes.ptrw(), field.data(), field.size() * sizeof(float));
    Dictionary result;
    result["spans"] = spans;
    result["values"] = bytes;
    result["width"] = width;
    result["height"] = height;
    return result;
}

// Both full-resolution foot contact and quarter-resolution canopy shade
// use the same poses. Coverage is a maximum, independent of insertion order.
PackedByteArray TerrainKernel::contact_masks(const Array &templates, const Array &poses, int64_t pixels,
                                            int64_t margin, int64_t stride, double ground_scale) {
    if (pixels <= 0 || pixels > 4096 || margin < 0 || margin > 32 || stride < 1 || stride > pixels ||
        !std::isfinite(ground_scale) || ground_scale <= 0 || templates.size() != poses.size()) return {};
    const int side = int(pixels / stride + 2 * margin);
    const Rect2i clip(-margin, -margin, side, side);
    PackedByteArray field;
    uint8_t *out = nullptr;
    for (int i = 0, n = templates.size(); i < n; ++i) {
        const Dictionary mask = templates[i];
        if (mask.is_empty()) continue;
        const Rect2i rect = mask["rect"];
        if (!rect.has_area()) continue;
        const PackedByteArray values = mask["values"];
        if (int64_t(rect.size.x) * rect.size.y != values.size()) return {};
        const auto *ink = values.ptr();
        const Transform3D pose = poses[i];
        const auto &b = pose.basis;
        const Vector2 origin = Vector2(pose.origin.x, pose.origin.z / ground_scale) / real_t(stride);
        const Transform2D map(Vector2(b[0].x, b[2].x / ground_scale), Vector2(b[0].z * ground_scale, b[2].z), origin);
        if (!map.is_finite()) return {};
        // Undo float32 ground stretch before testing exact native placement.
        const auto snapped = origin.round();
        const bool translated = map[0] == Vector2(1, 0) && map[1] == Vector2(0, 1) &&
                                origin.distance_squared_to(snapped) < 1e-8;
        const Vector2i offset = Vector2i(snapped) + rect.position;
        Rect2i bounds(offset, rect.size);
        if (!translated) {
            const auto area = map.xform(Rect2(rect));
            bounds.position = Vector2i(area.position.floor());
            bounds.size = Vector2i(area.get_end().ceil()) - bounds.position;
        }
        bounds = clip.intersection(bounds);
        if (!bounds.has_area()) continue;
        if (!out) {
            field.resize(side * side);
            out = field.ptrw();
        }
        const auto end = bounds.get_end();
        if (translated) {
            for (int y = bounds.position.y; y < end.y; ++y) {
                const int src = (y - offset.y) * rect.size.x - offset.x;
                const int dst = (y + margin) * side + margin;
                for (int x = bounds.position.x; x < end.x; ++x)
                    out[dst + x] = std::max(out[dst + x], ink[src + x]);
            }
        } else {
            const auto inverse = map.affine_inverse();
            for (int y = bounds.position.y; y < end.y; ++y)
                for (int x = bounds.position.x; x < end.x; ++x) {
                    const auto point = Vector2i(inverse.xform(Vector2(x + .5, y + .5)).floor());
                    if (!rect.has_point(point)) continue;
                    const auto local = point - rect.position;
                    auto &pixel = out[(y + margin) * side + x + margin];
                    pixel = std::max(pixel, ink[local.y * rect.size.x + local.x]);
                }
        }
    }
    return field;
}
