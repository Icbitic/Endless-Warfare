#include "extension.hpp"
#include <algorithm>
#include <cmath>
#include <functional>
#include <godot_cpp/classes/fast_noise_lite.hpp>
#include <godot_cpp/classes/random_number_generator.hpp>
#include <limits>
#include <queue>
#include <tuple>
#include <unordered_map>
#include <vector>
using namespace godot;
namespace {
constexpr double PI = 3.14159265358979323846;
double mix(double a, double b, double t) {
    return a + (b - a) * t;
}
double smooth(double a, double b, double v) {
    auto t = std::clamp((v - a) / (b - a), 0.0, 1.0);
    return t * t * (3 - 2 * t);
}
int64_t div_floor(int64_t a, int64_t b) {
    auto q = a / b;
    return q - (a < 0 && a % b != 0);
}
int64_t hash(int64_t x, int64_t y, int64_t salt) {
    auto v = (x * 73856093LL ^ y * 19349663LL ^ salt * 83492791LL) & 0x7fffffff;
    v = ((v ^ (v >> 16)) * 0x45d9f3b) & 0x7fffffff;
    return v ^ (v >> 16);
}
Ref<FastNoiseLite> noise(int seed, double frequency, int octaves = 3) {
    Ref<FastNoiseLite> f;
    f.instantiate();
    f->set_seed(seed);
    f->set_frequency(frequency);
    f->set_fractal_octaves(octaves);
    return f;
}
struct Shelf {
    Vector2i center;
    double width, reach;
    Ref<FastNoiseLite> field;
    std::vector<std::vector<Vector2>> ridges;
};
struct Seabed {
    int64_t seed;
    std::vector<Shelf> shelves;
    std::unordered_map<uint64_t, double> grid;
    Seabed(int64_t s, Array arches) : seed(s) {
        for (int i = 0; i < arches.size(); ++i) {
            Dictionary a = arches[i];
            Shelf shelf;
            shelf.center = a["center"];
            shelf.width = a["shelf_width"];
            shelf.reach = a["reach"];
            shelf.field = noise(int64_t(a["seed"]) ^ 0x5348454c, 1.0 / 480.0);
            Array lines = a["ridges"];
            for (int j = 0; j < lines.size(); ++j) {
                PackedVector2Array line = lines[j];
                std::vector<Vector2> points;
                for (int k = 0; k < line.size(); ++k)
                    points.push_back(line[k]);
                shelf.ridges.push_back(std::move(points));
            }
            shelves.push_back(std::move(shelf));
        }
    }
    double n(Vector2i p, int span, int salt) {
        auto x = div_floor(p.x, span), y = div_floor(p.y, span);
        double tx = double(p.x - x * span) / span, ty = double(p.y - y * span) / span;
        tx = tx * tx * (3 - 2 * tx);
        ty = ty * ty * (3 - 2 * ty);
        auto h = [&](int64_t a, int64_t b) { return double(hash(a, b, seed ^ salt) & 65535) / 65535.0; };
        return mix(mix(h(x, y), h(x + 1, y), tx), mix(h(x, y + 1), h(x + 1, y + 1), tx), ty);
    }
    double height(Vector2i cell) {
        Vector2 warp = Vector2(n(cell, 8192, 31) - .5, n(cell, 8192, 73) - .5) * 1800;
        Vector2i warped = cell + Vector2i(warp.round());
        double basin = 850 + n(cell, 16384, 101) * 800 + n(cell, 4096, 211) * 240;
        double ridge = std::pow(std::max(0.0, 1 - std::abs(n(warped, 4096, 307) - .5) * 7), 2) * 420;
        double trench = std::pow(std::max(0.0, 1 - std::abs(n(warped, 8192, 419) - .43) * 18), 3) * 360;
        double out = -basin + ridge - trench + (n(cell, 256, 521) - .5) * 28;
        for (auto &s : shelves) {
            Vector2 local = Vector2(cell - s.center);
            auto falloff = 1 - smooth(s.reach * .82, s.reach, local.length());
            if (falloff <= 0)
                continue;
            Vector2 point = local + Vector2(s.field->get_noise_2dv(local),
                                            s.field->get_noise_2d(local.x + 1731, local.y - 517)) *
                                        170;
            double distance = 1e20;
            for (auto &line : s.ridges)
                for (size_t j = 1; j < line.size(); ++j) {
                    Vector2 axis = line[j] - line[j - 1];
                    double t = std::clamp(double((point - line[j - 1]).dot(axis)) /
                                              std::max(double(axis.length_squared()), .001),
                                          0.0, 1.0);
                    distance = std::min(distance, double(point.distance_to(line[j - 1] + axis * t)));
                }
            double shelf = (1 - smooth(.55, 1.9, distance / s.width)) * falloff;
            double channels = std::pow(std::abs(s.field->get_noise_2dv(local * 1.7)), 1.5) * 100;
            double platform = -45 - std::abs(s.field->get_noise_2dv(local * .6)) * 45 - channels;
            out = mix(out, std::max(out, platform), shelf);
        }
        return std::min(out, -1.0);
    }
    double at(int64_t x, int64_t y) {
        uint64_t key = (uint64_t(uint32_t(x)) << 32) | uint32_t(y);
        auto i = grid.find(key);
        if (i != grid.end())
            return i->second;
        double v = height(Vector2i(x * 16, y * 16));
        grid.emplace(key, v);
        return v;
    }
    double sample(Vector2i p) {
        auto x = div_floor(p.x, 16), y = div_floor(p.y, 16);
        double tx = double(p.x - x * 16) / 16, ty = double(p.y - y * 16) / 16;
        return mix(mix(at(x, y), at(x + 1, y), tx), mix(at(x, y + 1), at(x + 1, y + 1), tx), ty);
    }
};
struct Node {
    Vector2 p;
    double radius, weight;
};
double kernel(Vector2 p, const std::vector<Node> &line) {
    double out = 0;
    for (size_t i = 1; i < line.size(); ++i) {
        Vector2 axis = line[i].p - line[i - 1].p;
        double t = std::clamp(
            double((p - line[i - 1].p).dot(axis)) / std::max(double(axis.length_squared()), .001), 0.0, 1.0);
        double d = p.distance_to(line[i - 1].p + axis * t) / mix(line[i - 1].radius, line[i].radius, t);
        double support = std::max(0.0, 1 - d * d);
        out = std::max(out, support * support * mix(line[i - 1].weight, line[i].weight, t));
    }
    return out;
}
struct Island {
    Seabed &sea;
    Vector2i center;
    double radius, angle, complexity, amplitude;
    std::vector<std::vector<Node>> ridges, bays;
    Ref<FastNoiseLite> warp, coast, detail;
    Island(Seabed &s, Dictionary recipe, double c) : sea(s), complexity(c) {
        center = recipe["center"];
        radius = recipe["radius"];
        angle = recipe["angle"];
        int seed = int64_t(recipe["seed"]);
        Ref<RandomNumberGenerator> rng;
        rng.instantiate();
        String key = String::num_int64(seed) + ":0:0:uplift-v2";
        auto digest = std::string(key.sha256_text().utf8().get_data());
        rng->set_seed(std::stoull(digest.substr(0, 15), nullptr, 16));
        auto f = [&](double a, double b) { return rng->randf_range(a, b); };
        auto ri = [&](int a, int b) { return rng->randi_range(a, b); };
        int style = ri(0, 3);
        double length = f(.52, .69), width = f(.32, .44), bend = f(-.26, .26);
        if (style == 1) {
            length = f(.38, .53);
            width = f(.43, .53);
        } else if (style == 2)
            bend = f(.34, .48) * (rng->randf() < .5 ? -1 : 1);
        else if (style == 3)
            width = f(.29, .37);
        std::vector<Node> points;
        for (int i = 0; i < 7; ++i) {
            double t = (i - 3) / 3.0, breadth = mix(width, f(.12, .21), std::pow(std::abs(t), 1.4));
            points.push_back({Vector2(t * length * radius, (t * t + std::sin(t * PI) * .3) * bend * radius),
                              breadth * radius * f(.85, 1.17), f(.95, 1.18)});
        }
        ridges.push_back(points);
        int branches = ri(3, 5) + (style == 3);
        double first_side = rng->randf() < .5 ? -1 : 1;
        for (int i = 0; i < branches; ++i) {
            Node start = points[ri(1, 5)];
            double side = first_side * (i % 2 == 0 ? -1 : 1);
            Vector2 tip =
                (start.p + Vector2(f(-.28, .28), side * f(.35, .7)) * radius).limit_length(radius * .84);
            Vector2 middle = start.p.lerp(tip, f(.45, .65)) + Vector2(f(-.09, .09) * radius, 0);
            Node mid{middle, radius * f(.15, .24), f(.95, 1.12)},
                end{tip, radius * f(.08, .16), f(.82, 1.06)};
            ridges.push_back({start, mid, end});
        }
        int count = ri(3, 6);
        double phase = f(0, 2 * PI);
        for (int i = 0; i < count; ++i) {
            double a = phase + (i + f(-.35, .35)) * 2 * PI / count;
            Vector2 inner = Vector2::from_angle(a + f(-.22, .22)) * radius * f(.3, .56),
                    outer = Vector2::from_angle(a) * radius * 1.08;
            Vector2 middle = inner.lerp(outer, .45) + Vector2::from_angle(a + PI * .5) * f(-.1, .1) * radius;
            Node start{inner, radius * f(.05, .11), f(.82, 1)}, mid{middle, radius * f(.12, .2), 1},
                end{outer, radius * f(.18, .3), 1};
            bays.push_back({start, mid, end});
        }
        warp = noise(seed, 1 / std::max(12.0, radius * .72), 2);
        coast = noise(seed ^ 74293, 1 / std::max(8.0, radius * .23), 2);
        detail = noise(seed ^ 193477, 1 / std::max(6.0, radius * .055), 2);
        amplitude = std::abs(sea.sample(center)) + f(75, 110);
    }
    double sample(Vector2i cell) {
        Vector2 local = Vector2(cell - center), p = local.rotated(-angle);
        p += Vector2(warp->get_noise_2dv(p), warp->get_noise_2d(p.x + 497, p.y - 179)) * radius * .18 *
             complexity;
        double uplift = 0, incision = 0;
        for (auto &line : ridges)
            uplift = std::max(uplift, kernel(p, line));
        for (auto &line : bays)
            incision = std::max(incision, kernel(p, line));
        uplift *= 1 - incision * .96 * complexity;
        double variation =
            coast->get_noise_2dv(p) * 28 + detail->get_noise_2dv(p) * std::min(8.0, radius * .07);
        double edge = 1 - smooth(.85, .96, local.length() / radius);
        return sea.sample(cell) +
               (amplitude * uplift + variation * std::min(uplift * 4, 1.0) * complexity) * edge;
    }
};
} // namespace
PackedFloat32Array TerrainKernel::seabed_grid(Vector2i origin, Vector2i size, int64_t seed, Array arches,
                                             int64_t stride) {
    PackedFloat32Array result;
    if (size.x < 1 || size.y < 1 || int64_t(size.x) * size.y > 1048576 || stride < 1 || stride > 1024 ||
        int64_t(origin.x) + (size.x - 1) * stride > std::numeric_limits<int32_t>::max() ||
        int64_t(origin.y) + (size.y - 1) * stride > std::numeric_limits<int32_t>::max())
        return result;
    Seabed field(seed, arches);
    result.resize(size.x * size.y);
    auto out = result.ptrw();
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x)
            out[y * size.x + x] = field.sample(origin + Vector2i(x * stride, y * stride));
    return result;
}

PackedFloat32Array TerrainKernel::distance_grid(Vector2i size, const PackedByteArray &sources,
                                                int64_t radius) {
    PackedFloat32Array result;
    if (size.x < 1 || size.y < 1 || int64_t(size.x) * size.y > 1048576 ||
        sources.size() != int64_t(size.x) * size.y || radius < 1 || radius > 64)
        return result;
    result.resize(sources.size());
    auto out = result.ptrw();
    auto land = sources.ptr();
    const int squared_limit = radius * radius;
    for (int i = 0; i < sources.size(); ++i)
        out[i] = land[i] ? 0.0f : float(squared_limit + 1);
    struct Offset { int x, y, squared; };
    std::vector<Offset> stencil;
    for (int y = -radius; y <= radius; ++y)
        for (int x = -radius; x <= radius; ++x)
            if (x * x + y * y <= squared_limit)
                stencil.push_back({x, y, x * x + y * y});
    // Only boundary sources can be nearest to water. A bounded circular
    // stencil gives exact Euclidean distances without a tile-sized world grid.
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x) {
            int index = y * size.x + x;
            if (!land[index] || (x > 0 && y > 0 && x + 1 < size.x && y + 1 < size.y &&
                land[index - 1] && land[index + 1] && land[index - size.x] && land[index + size.x]))
                continue;
            for (const auto &offset : stencil) {
                int nx = x + offset.x, ny = y + offset.y;
                if (nx >= 0 && ny >= 0 && nx < size.x && ny < size.y) {
                    auto &value = out[ny * size.x + nx];
                    value = std::min(value, float(offset.squared));
                }
            }
        }
    for (int i = 0; i < sources.size(); ++i)
        out[i] = std::sqrt(out[i]);
    return result;
}

PackedInt32Array TerrainKernel::partition_grid(Vector2i size, const PackedInt32Array &reservations,
                                               Array footprints, const PackedByteArray &mask) {
    PackedInt32Array result;
    const int64_t count = int64_t(size.x) * size.y;
    if (size.x < 1 || size.y < 1 || count > 1048576 || reservations.size() != count || mask.size() != count)
        return result;
    std::vector<Rect2i> bounds;
    for (int i = 0; i < footprints.size(); ++i) {
        if (footprints[i].get_type() != Variant::RECT2I)
            return result;
        Rect2i rect = footprints[i];
        if (rect.size.x < 1 || rect.size.y < 1 || rect.position.x < 0 || rect.position.y < 0 ||
            int64_t(rect.position.x) + rect.size.x > size.x || int64_t(rect.position.y) + rect.size.y > size.y)
            return result;
        bounds.push_back(rect);
    }
    for (int64_t i = 0; i < count; ++i)
        if (reservations[i] < 0 || reservations[i] > int(bounds.size()) || (reservations[i] && !mask[i]))
            return result;
    result = reservations;
    auto owners = result.ptrw();
    auto allowed = mask.ptr();
    using Candidate = std::tuple<int64_t, int32_t, int64_t>;
    std::priority_queue<Candidate, std::vector<Candidate>, std::greater<Candidate>> pending;
    std::vector<int64_t> best_distance(count, std::numeric_limits<int64_t>::max());
    std::vector<int32_t> best_owner(count, 0);
    auto offer = [&](int64_t index, int32_t code) {
        int x = index % size.x;
        for (auto next : {index - size.x, index - 1, index + 1, index + size.x}) {
            if (next < 0 || next >= count || (next == index - 1 && x == 0) ||
                (next == index + 1 && x == size.x - 1) || !allowed[next] || owners[next])
                continue;
            const auto &rect = bounds[code - 1];
            int64_t nx = next % size.x, ny = next / size.x;
            int64_t dx = std::max({int64_t(rect.position.x) - nx, int64_t(0), nx - rect.get_end().x + 1});
            int64_t dy = std::max({int64_t(rect.position.y) - ny, int64_t(0), ny - rect.get_end().y + 1});
            int64_t distance = dx * dx + dy * dy;
            if (distance < best_distance[next] || (distance == best_distance[next] && code < best_owner[next])) {
                best_distance[next] = distance;
                best_owner[next] = code;
                pending.emplace(distance, code, next);
            }
        }
    };
    for (int64_t i = 0; i < count; ++i)
        if (owners[i])
            offer(i, owners[i]);
    while (!pending.empty()) {
        auto [distance, code, index] = pending.top();
        pending.pop();
        if (owners[index] || distance != best_distance[index] || code != best_owner[index])
            continue;
        // The offering chunk already has this owner and never changes. Every
        // assignment therefore preserves cardinal connectivity to its island.
        owners[index] = code;
        offer(index, code);
    }
    for (int64_t i = 0; i < count; ++i)
        if (allowed[i] && !owners[i])
            return PackedInt32Array();
    return result;
}
PackedFloat32Array TerrainKernel::island_grid(Dictionary recipe, int64_t seed, Array arches,
                                              double complexity) {
    Rect2i bounds = recipe["bounds"];
    PackedFloat32Array result;
    if (bounds.size.x < 1 || bounds.size.y < 1 || int64_t(bounds.size.x) * bounds.size.y > 1048576)
        return result;
    Seabed sea(seed, arches);
    Island field(sea, recipe, complexity);
    result.resize(bounds.size.x * bounds.size.y);
    auto out = result.ptrw();
    for (int y = 0; y < bounds.size.y; ++y)
        for (int x = 0; x < bounds.size.x; ++x)
            out[y * bounds.size.x + x] = field.sample(bounds.position + Vector2i(x, y));
    return result;
}
