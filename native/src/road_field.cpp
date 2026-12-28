#include "extension.hpp"
#include "content_rules.hpp"
#include <godot_cpp/classes/a_star_grid2d.hpp>
#include <godot_cpp/classes/fast_noise_lite.hpp>
#include <algorithm>
#include <cmath>

using namespace godot;

// Rasterize the four samples per cell directly into a one-cell cardinal path.
// Preserve the original float vector operations, including horizontal ties.
TypedArray<Vector2i> TerrainKernel::trail_curve(Vector2 start, Vector2 first, Vector2 second, Vector2 end) {
    const double length = double(start.distance_to(first)) + first.distance_to(second) + second.distance_to(end);
    ERR_FAIL_COND_V(!std::isfinite(length) || length > 8192, {});
    const int steps = std::max(1, int(std::ceil(length * 4.0)));
    TypedArray<Vector2i> result;
    Vector2i current = start.round();
    result.append(current);
    for (int i = 1; i <= steps; ++i) {
        const double f = double(i) / steps;
        const real_t u = 1.0 - f, t = f;
        const Vector2 p = start * u * u * u + first * 3.0f * u * u * t +
                          second * 3.0f * u * t * t + end * t * t * t;
        const Vector2i target = p.round();
        while (current != target) {
            const Vector2i dx(current.x + (target.x > current.x ? 1 : -1), current.y);
            const Vector2i dy(current.x, current.y + (target.y > current.y ? 1 : -1));
            const bool horizontal = current.y == target.y || (current.x != target.x &&
                    Vector2(dx).distance_squared_to(p) <= Vector2(dy).distance_squared_to(p));
            current = horizontal ? dx : dy;
            result.append(current);
        }
    }
    return result;
}

// The same classification drives curved approaches, grid searches and shortcuts.
// A negative cost admits only the gate itself. Zero excludes even the gate.
PackedFloat64Array TerrainKernel::road_costs(int64_t side, const PackedByteArray &land,
        const Dictionary &terrain, const PackedByteArray &walkable, Vector2i center,
        int64_t clearance, const Ref<FastNoiseLite> &noise) {
    ERR_FAIL_COND_V(side < 1 || side > 1024 || land.size() != side * side || noise.is_null(), {});
    ERR_FAIL_COND_V(clearance < 0 || clearance > 2048, {});
    PackedFloat64Array result;
    result.resize(land.size());
    result.fill(0.0);
    auto *out = result.ptrw();
    for (int cy = 0; cy * 32 < side; ++cy) for (int cx = 0; cx * 32 < side; ++cx) {
        const PackedInt32Array tiles = terrain.get(Vector2i(cx, cy), PackedInt32Array());
        if (tiles.is_empty()) continue;
        ERR_FAIL_COND_V(tiles.size() != 1024, {});
        for (int dy = 0; dy < 32; ++dy) for (int dx = 0; dx < 32; ++dx) {
            const int x = cx * 32 + dx, y = cy * 32 + dy;
            if (x >= side || y >= side) continue;
            const int i = y * side + x;
            if (!land[i] || Vector2i(x, y).distance_squared_to(center) <= clearance * clearance) continue;
            const int tile = tiles[dy * 32 + dx];
            if (tile < 0 || tile >= walkable.size() || !walkable[tile]) continue;
            const bool coast = !x || !y || x + 1 == side || y + 1 == side ||
                !land[i - 1] || !land[i + 1] || !land[i - side] || !land[i + side];
            const double variation = noise->get_noise_2d(x, y);
            const double cost = 1.1 + (tile == int(ew::Tile::MUD) ? 0.65 : 0.0) + (variation + 1.0) * 0.08;
            out[i] = coast ? -cost : cost;
        }
    }
    return result;
}

// Keep Godot in charge of A* and the order in which equally good paths win.
// Only the sparse junction and entrance constraints change between searches.
void TerrainKernel::prepare_road_grid(const Ref<AStarGrid2D> &grid, int64_t side,
        const PackedFloat64Array &costs) {
    ERR_FAIL_COND(grid.is_null() || grid->is_dirty() || side < 1 || side > 1024 || costs.size() != side * side);
    const Rect2i rect = grid->get_region();
    ERR_FAIL_COND(!Rect2i(0, 0, side, side).encloses(rect));
    const Vector2i end = rect.get_end();
    for (int y = rect.position.y; y < end.y; ++y) for (int x = rect.position.x; x < end.x; ++x) {
        const double cost = costs[y * side + x];
        if (cost > 0) grid->set_point_weight_scale(Vector2i(x, y), cost);
        else grid->set_point_solid(Vector2i(x, y));
    }
}
