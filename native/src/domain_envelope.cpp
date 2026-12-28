#include "extension.hpp"
#include <godot_cpp/classes/bit_map.hpp>
#include <algorithm>
#include <cmath>
#include <vector>

using namespace godot;

namespace {
struct Component { std::vector<int> cells; Rect2i bounds; };

template<class Visit> void neighbors(int index, Vector2i size, Visit visit) {
    int x = index % size.x;
    if (index >= size.x) visit(index - size.x);
    if (x > 0) visit(index - 1);
    if (x + 1 < size.x) visit(index + 1);
    if (index + size.x < size.x * size.y) visit(index + size.x);
}

std::vector<Component> components(const std::vector<uint8_t> &mask, Vector2i size) {
    std::vector<uint8_t> seen(mask.size());
    std::vector<Component> result;
    for (int start = 0; start < int(mask.size()); ++start) {
        if (!mask[start] || seen[start]) continue;
        Component component{{start}, Rect2i(Vector2i(start % size.x, start / size.x), Vector2i(1, 1))};
        seen[start] = 1;
        for (size_t head = 0; head < component.cells.size(); ++head) {
            int i = component.cells[head];
            component.bounds = component.bounds.expand(Vector2i(i % size.x, i / size.x));
            neighbors(i, size, [&](int next) {
                if (mask[next] && !seen[next]) { seen[next] = 1; component.cells.push_back(next); }
            });
        }
        result.push_back(std::move(component));
    }
    return result;
}

std::vector<uint8_t> reachable(const std::vector<uint8_t> &mask, Vector2i size,
                               const std::vector<int> &seeds, uint8_t value) {
    std::vector<uint8_t> seen(mask.size());
    std::vector<int> queue;
    queue.reserve(mask.size());
    for (int i : seeds) {
        if (!seen[i]) { seen[i] = 1; queue.push_back(i); }
    }
    for (size_t head = 0; head < queue.size(); ++head)
        neighbors(queue[head], size, [&](int next) {
            if (!seen[next] && mask[next] == value) { seen[next] = 1; queue.push_back(next); }
        });
    return seen;
}

void close_inlets(std::vector<uint8_t> &keep, Vector2i size, int radius) {
    for (const auto &component : components(keep, size)) {
        auto bounds = component.bounds.grow(radius + 1);
        Ref<BitMap> bitmap;
        bitmap.instantiate();
        bitmap->create(bounds.size);
        for (int i : component.cells) bitmap->set_bitv(Vector2i(i % size.x, i / size.x) - bounds.position, true);
        const Rect2i area(Vector2i(), bounds.size);
        // Use the engine's same circular morphology as the authored geography.
        bitmap->grow_mask(radius, area);
        bitmap->grow_mask(-radius, area);
        for (int y = component.bounds.position.y; y < component.bounds.get_end().y; ++y)
            for (int x = component.bounds.position.x; x < component.bounds.get_end().x; ++x)
                if (bitmap->get_bitv(Vector2i(x, y) - bounds.position)) keep[y * size.x + x] = 1;
    }
}

void fill_holes(std::vector<uint8_t> &keep, Vector2i size) {
    std::vector<int> seeds;
    for (int i = 0; i < int(keep.size()); ++i) {
        int x = i % size.x, y = i / size.x;
        if (!keep[i] && (x == 0 || x + 1 == size.x || y == 0 || y + 1 == size.y)) seeds.push_back(i);
    }
    auto exterior = reachable(keep, size, seeds, 0);
    for (size_t i = 0; i < keep.size(); ++i) if (!exterior[i]) keep[i] = 1;
}
} // namespace

Dictionary TerrainKernel::domain_envelope(Vector2i size, const PackedInt32Array &owners,
                                          const PackedByteArray &coast, const PackedFloat32Array &depths,
                                          int64_t coastal_reach, int64_t shelf_reach, double shelf_depth,
                                          int64_t closing_radius) {
    const int64_t count = int64_t(size.x) * size.y;
    if (size.x < 1 || size.y < 1 || count > 1048576 || owners.size() != count || coast.size() != count ||
        depths.size() != count || coastal_reach < 0 || coastal_reach > shelf_reach || shelf_reach < 32 ||
        shelf_reach > 2048 || shelf_reach % 32 || shelf_depth <= 0 || !std::isfinite(shelf_depth) ||
        closing_radius < 1 || closing_radius > 64) return {};
    for (int i = 0; i < count; ++i)
        if (owners[i] < 0 || coast[i] > 1 || depths[i] < 0 || !std::isfinite(depths[i])) return {};
    auto distances = distance_grid(size, coast, shelf_reach / 32);
    std::vector<uint8_t> keep(count), shelf_mask(count);
    std::vector<int> reservations;
    for (int i = 0; i < count; ++i) {
        double distance = distances[i] * 32.0;
        bool coastal = owners[i] || distance <= coastal_reach;
        bool shelf = std::pow(distance / shelf_reach, 2) + std::pow(depths[i] / shelf_depth, 2) <= 1.0;
        keep[i] = coastal || shelf;
        shelf_mask[i] = shelf && !coastal;
        if (owners[i]) reservations.push_back(i);
    }
    int passes = 0;
    while (true) {
        auto before = std::count(keep.begin(), keep.end(), uint8_t(1));
        close_inlets(keep, size, closing_radius);
        fill_holes(keep, size);
        ++passes;
        if (std::count(keep.begin(), keep.end(), uint8_t(1)) == before) break;
    }
    keep = reachable(keep, size, reservations, 1);
    PackedByteArray mask;
    mask.resize(count);
    auto output = mask.ptrw();
    int retained = 0, shelf_chunks = 0;
    for (int i = 0; i < count; ++i) {
        output[i] = keep[i];
        retained += keep[i];
        shelf_chunks += keep[i] && shelf_mask[i];
    }
    Dictionary stats;
    stats["reserved_chunks"] = int(reservations.size());
    stats["shelf_chunks"] = shelf_chunks;
    stats["retained_chunks"] = retained;
    stats["coastal_groups"] = int(components(keep, size).size());
    stats["closure_passes"] = passes;
    Dictionary result;
    result["mask"] = mask;
    result["statistics"] = stats;
    return result;
}
