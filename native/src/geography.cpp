#include "coordinate_hash.hpp"
#include "extension.hpp"
#include "terrain_resources.hpp"
#include "geography.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <godot_cpp/classes/random_number_generator.hpp>
#include <limits>
#include <numeric>
#include <unordered_set>
using namespace godot;
namespace {
constexpr double pi = 3.14159265358979323846;
double mix(double a, double b, double t) { return a + (b - a) * t; }
double smooth(double a, double b, double v) {
    double t = std::clamp((v - a) / (b - a), 0.0, 1.0);
    return t * t * (3 - 2 * t);
}
// Uniform-grid monotone Hermite interpolation. Harmonic tangents agree on
// both sides of a knot and preserve the central interval's range. Unlike an
// unrestricted cubic, this cannot raise new land in a wholly submerged patch.
std::array<double, 4> curve(double a, double b, double c, double d) {
    auto tangent = [](double left, double right) {
        return left * right > 0 ? 2 * left * right / (left + right) : 0.0;
    };
    double span = c - b, start = tangent(b - a, span), end = tangent(span, d - c);
    return {b, start, 3 * span - 2 * start - end, start + end - 2 * span};
}
double evaluate(const std::array<double, 4> &c, double t) {
    return c[0] + t * (c[1] + t * (c[2] + t * c[3]));
}
double derivative(const std::array<double, 4> &c, double t) {
    return c[1] + t * (2 * c[2] + t * 3 * c[3]);
}
int64_t floor_div(int64_t a, int64_t b) { return a / b - (a < 0 && a % b != 0); }
// Adjacent seabed samples usually interpolate the same four lattice nodes.
// Keep just the last square per layer on each sampling thread. Both sparse
// lookups and the dense region pass use exactly the same interpolation.
struct Square {
    int64_t x = INT64_MIN, y = 0, seed = 0;
    double a, b, c, d;
};
template <int span, int salt>
double lattice(Vector2i cell, int64_t seed, Square &square) {
    auto x = floor_div(cell.x, span), y = floor_div(cell.y, span);
    if (x != square.x || y != square.y || seed != square.seed) {
        // Wrap lattice nodes so value and derivative agree across the date line.
        constexpr int64_t period = 786432 / span;
        auto h = [&](int64_t a, int64_t b) {
            a -= floor_div(a + period / 2, period) * period;
            return double(ew::coordinate_hash(a, b, seed ^ salt) & 65535) / 65535.0;
        };
        square = {x, y, seed, h(x, y), h(x + 1, y), h(x, y + 1), h(x + 1, y + 1)};
    }
    double tx = double(cell.x - x * span) / span, ty = double(cell.y - y * span) / span;
    tx = tx * tx * (3 - 2 * tx);
    ty = ty * ty * (3 - 2 * ty);
    return mix(mix(square.a, square.b, tx), mix(square.c, square.d, tx), ty);
}
Ref<FastNoiseLite> noise(int seed, double span, int octaves = 3) {
    Ref<FastNoiseLite> out;
    out.instantiate();
    out->set_seed(seed);
    out->set_frequency(1.0 / span);
    out->set_fractal_octaves(octaves);
    return out;
}
struct RidgePoint { Vector2 p; double width, height; };
struct Ridge { std::vector<RidgePoint> points; };
struct Segment {
    RidgePoint a, b;
    Vector2 axis;
    double length_squared;
};
struct Province { Vector2 center; double radius; };

class Landform {
    Ref<RandomNumberGenerator> rng;
    Ref<FastNoiseLite> warp, broad, erosion, grain;
    double rotation, scale, reach, fracture_span;
    int seed;
    std::vector<Ridge> ridges;
    std::vector<Segment> segments;
    double uplift_margin;
    static constexpr int bin_size = 512;
    int bin_radius;
    static constexpr int warp_scale = 260;
    static constexpr double ridge_limit = 3.5;
    struct Bin {
        std::vector<Segment> segments;
        bool in_reach = false;
    };
    std::vector<Bin> bins;
    int bin(double x) const { return int(std::floor(x / bin_size)) + bin_radius; }
    const std::vector<Segment> &nearby(Vector2 p) const {
        int x = bin(p.x), y = bin(p.y), side = bin_radius * 2;
        if (x < 0 || y < 0 || x >= side || y >= side) return segments;
        return bins[y * side + x].segments;
    }
    std::vector<Province> lagoons;
    std::vector<std::array<Vector2, 2>> gateways;
    // Sequence random draws before passing arguments. C++ leaves argument order
    // to the compiler, but every host must build the same islands for a seed.
    double f(double a, double b) { return rng->randf_range(a, b); }
    int ri(int a, int b) { return rng->randi_range(a, b); }
    void line(const std::vector<Vector2> &points, double width, double elevation) {
        Ridge ridge;
        for (size_t i = 0; i < points.size(); ++i) {
            double taper = .72 + .28 * std::sin(pi * double(i + 1) / (points.size() + 1));
            ridge.points.push_back({points[i], width * taper * f(.82, 1.18), elevation * f(.86, 1.14)});
        }
        ridges.push_back(std::move(ridge));
    }
    void arm(Vector2 root, double heading, double length, double width, double elevation) {
        double bend = f(-.35, .35) * length;
        std::vector<Vector2> points;
        for (int i = 0; i < 5; ++i) {
            double t = i / 4.0;
            points.push_back(root + Vector2(t * length, std::sin(t * pi) * bend).rotated(heading));
        }
        line(points, width, elevation);
    }
    void crescent(Vector2 center, double radius, double start, double sweep, double width, double elevation) {
        double stretch = f(.7, 1.15), phase = f(0, 2 * pi);
        std::vector<Vector2> points;
        for (int i = 0; i < 13; ++i) {
            double a = start + sweep * i / 12.0;
            double r = radius * (1 + .13 * std::sin(a * 3 + phase) + .07 * std::sin(a * 5 - phase));
            points.push_back(center + Vector2(std::cos(a) * r, std::sin(a) * r * stretch));
        }
        line(points, width, elevation);
    }
    void province(Vector2 center, double size, double heading, double width, double elevation) {
        if (family == 1) {
            crescent(center, size, heading - 1.6, f(2.7, 3.9), width, elevation);
            if (rng->randf() < .7)
                crescent(center + Vector2(250, -450).rotated(heading), size * .62, heading - 1.3,
                         f(1.2, 2.3), width * .55, elevation * .8);
        } else if (family == 2) {
            int count = ri(4, 7);
            for (int i = 0; i < count; ++i) {
                Vector2 offset = Vector2(f(-.25, .25) * size, (i - (count - 1) * .5) * size * .22).rotated(heading);
                const double angle = heading + f(-.12, .12);
                const double length = size * f(1.1, 1.85);
                arm(center + offset - Vector2(size * .8, 0).rotated(heading), angle, length,
                    width * f(.2, .4), elevation);
            }
        } else if (family == 3) {
            crescent(center, size * .74, heading, 2 * pi, width * .45, elevation * .88);
            lagoons.push_back({center, size * .8});
            for (int i = 0; i < ri(2, 4); ++i) {
                double a = heading + f(0, 2 * pi);
                gateways.push_back({center + Vector2::from_angle(a) * size * .43,
                                    center + Vector2::from_angle(a + f(-.12, .12)) * size * 1.15});
            }
        } else {
            arm(center - Vector2(size * .8, 0).rotated(heading), heading, size * 1.7, width, elevation);
            int count = ri(3, 5);
            for (int i = 0; i < count; ++i) {
                Vector2 root = center + Vector2(f(-.65, .65) * size, 0).rotated(heading);
                double side = i % 2 == 0 ? -1 : 1;
                const double angle = heading + side * f(.7, 1.5);
                const double length = size * f(.55, 1.1);
                arm(root, angle, length, width * f(.45, .75), elevation * .9);
            }
        }
    }
    void index_ridges() {
        // Distances to a line segment can change by at most the distance
        // travelled. Bound the nearest ridge over each square, including
        // its taper. Retain candidates for either distance or uplift in
        // their original order, including submerged ridges in lagoons.
        bin_radius = int(std::ceil(reach / bin_size)) + 1;
        const int side = bin_radius * 2;
        const double radius = std::sqrt(.5) * bin_size + 1;
        // Include both axes of the noise warp before skipping a deep-water bin.
        const double warped_radius = radius + 2 * warp_scale;
        bins.resize(side * side);
        std::vector<double> min_distance(segments.size());
        for (int y = 0; y < side; ++y) {
            for (int x = 0; x < side; ++x) {
                Vector2 p((x - bin_radius + .5) * bin_size, (y - bin_radius + .5) * bin_size);
                if (p.length() > reach + warped_radius) continue;
                auto &tile = bins[y * side + x];
                double upper = ridge_limit;
                for (const auto &lagoon : lagoons) {
                    double d = p.distance_to(lagoon.center) - 1.3 * lagoon.radius;
                    if (d <= radius) upper = 1e20;
                    if (d <= warped_radius) tile.in_reach = true;
                }
                for (size_t i = 0; i < segments.size(); ++i) {
                    const auto &[a, b, axis, length_squared] = segments[i];
                    double t = std::clamp(double((p - a.p).dot(axis)) / length_squared, 0.0, 1.0);
                    double d = p.distance_to(a.p + axis * t);
                    upper = std::min(upper, (d + radius) / std::min(a.width, b.width));
                    double width = std::max(a.width, b.width);
                    min_distance[i] = (d - radius) / width;
                    if (d <= warped_radius + ridge_limit * width) tile.in_reach = true;
                }
                const double limit = std::sqrt(upper * upper + uplift_margin);
                for (size_t i = 0; i < segments.size(); ++i)
                    if (min_distance[i] <= limit) tile.segments.push_back(segments[i]);
            }
        }
    }

    // Warped fractures separate flooded highlands into bounded islands. Their
    // irregular cells are only valleys in the field, never coastline polygons.
    double shore_erosion = 0;
    double fracture(Vector2 p) const {
        p += Vector2(warp->get_noise_2dv(p * 1.8), warp->get_noise_2d(p.x * 1.8 + 371, p.y * 1.8 - 817)) * 145;
        if (family == 2)
            p = Vector2(p.x / 1.45, p.y * 1.25);
        p /= fracture_span;
        int x = int(std::floor(p.x)), y = int(std::floor(p.y));
        double first = 1e20, second = 1e20;
        auto visit = [&](int dx, int dy) {
            uint32_t h = ew::coordinate_hash(x + dx, y + dy, seed ^ 0x4641554c);
            Vector2 site(x + dx + .5 + ((h & 65535) / 65535.0 - .5) * .88,
                         y + dy + .5 + ((h >> 16) / 65535.0 - .5) * .88);
            double d = p.distance_squared_to(site);
            if (d < first) { second = first; first = d; }
            else second = std::min(second, d);
        };
        for (int dy = -1; dy <= 1; ++dy)
            for (int dx = -1; dx <= 1; ++dx)
                visit(dx, dy);
        // Jitter stays inside each cell. No point on the outer ring can
        // displace either neighbour if both are within one lattice unit.
        if (second > 1) {
            for (int dx = -2; dx <= 2; ++dx) {
                visit(dx, -2);
                visit(dx, 2);
            }
            for (int dy = -1; dy <= 1; ++dy) {
                visit(-2, dy);
                visit(2, dy);
            }
        }
        return (double(std::sqrt(float(second))) - std::sqrt(float(first))) * fracture_span;
    }

  public:
    int family, composition;
    Landform(int land_seed, double island_scale, double support, int selected_family, int selected_composition, double erosion_strength)
        : scale(island_scale), reach(support), seed(land_seed), shore_erosion(erosion_strength) {
        rng.instantiate();
        rng->set_seed(seed);
        double pick = rng->randf();
        family = selected_family >= 0 ? selected_family : (pick < .45 ? 0 : pick < .7 ? 1 : pick < .9 ? 2 : 3);
        composition = selected_composition >= 0 ? selected_composition : ri(0, 3);
        rotation = f(0, 2 * pi);
        fracture_span = (280 + 280 * scale) * f(.85, 1.15);
        warp = noise(seed ^ 10331, 820, 2);
        broad = noise(seed ^ 19793, 640, 3);
        erosion = noise(seed ^ 39163, 180, 3);
        grain = noise(seed ^ 81701, 65, 2);
        double width = f(650, 1050), elevation = f(130, 180);
        if (family == 1)
            width *= .72;
        if (composition == 0) { // An uneven, open inner sea.
            double radius = f(2300, 3100), start = f(-pi, pi), sweep = f(4.2, 5.45);
            if (family == 3) {
                province(Vector2(-1400, -700), 2050, start, width, elevation);
                province(Vector2(1900, 1200), 1350, start + 1, width, elevation);
            } else if (family == 2) {
                for (int i = 0; i < 4; ++i) {
                    double a = start + sweep * i / 3.0;
                    province(Vector2(std::cos(a) * radius, std::sin(a) * radius * .8),
                             f(1100, 1600), start + .5, width * .85, elevation);
                }
            } else {
                const double center_x = f(-400, 400);
                crescent(Vector2(center_x, f(-300, 300)), radius, start, sweep, width, elevation);
                arm(Vector2::from_angle(start + sweep * .35) * radius, start + sweep * .35 - 1,
                    f(1300, 2300), width * .65, elevation);
                arm(Vector2::from_angle(start + sweep * .8) * radius, start + sweep * .8 + 1,
                    f(1300, 2100), width * .45, elevation * .8);
            }
        } else if (composition == 1) { // Unequal provinces across a deep crossing.
            const double west_size = f(1700, 2200);
            province(Vector2(-2450, -700), west_size, f(-.45, .45), width, elevation);
            const double east_size = f(1200, 1750);
            province(Vector2(2450, 700), east_size, f(-.8, .8), width * .8, elevation * .88);
            const double heading = f(-.2, .5);
            arm(Vector2(-250, -1850), heading, f(600, 1000), width * .28, elevation * .8);
        } else if (composition == 2) { // Dense highlands fade into ocean outliers.
            const double size = f(1800, 2350);
            province(Vector2(-1900, 0), size, f(-.4, .4), width, elevation);
            const double heading = f(-.25, .25);
            arm(Vector2(-300, -200), heading, f(3800, 4400), width * .4, elevation * .82);
            arm(Vector2(2400, 600), f(.6, 1.3), 1500, width * .2, elevation * .7);
        } else { // Uneven branching arms and broad bays.
            const double size = f(1300, 1750);
            province(Vector2(-800, -200), size, f(-.4, .4), width, elevation);
            int count = ri(3, 5);
            double heading = f(0, 2 * pi);
            for (int i = 0; i < count; ++i) {
                double a = heading + i * 2 * pi / count + f(-.4, .4);
                Vector2 root = Vector2::from_angle(a) * f(600, 1100);
                if (family == 3)
                    province(root + Vector2::from_angle(a) * 1700, f(900, 1500), a, width, elevation);
                else {
                    const double length = f(2300, 3900);
                    const double span = width * f(.35, .75);
                    arm(root, a, length, span, elevation * f(.7, 1));
                }
            }
        }
        // The uplift is the maximum of Gaussian profiles. A farther segment
        // cannot win once even its largest possible height falls below the
        // nearest segment's smallest. Precompute that bound once per field.
        double low = std::numeric_limits<double>::infinity(), high = 0;
        for (const auto &ridge : ridges) {
            for (const auto &point : ridge.points) {
                low = std::min(low, point.height);
                high = std::max(high, point.height);
            }
            for (size_t i = 1; i < ridge.points.size(); ++i) {
                auto &a = ridge.points[i - 1];
                auto &b = ridge.points[i];
                Vector2 axis = b.p - a.p;
                segments.push_back({a, b, axis, std::max(double(axis.length_squared()), .001)});
            }
        }
        uplift_margin = std::log(high / low) / 1.65;
        index_ridges();
    }
    double height(Vector2 local, double background) const {
        double radius = local.length();
        if (radius >= reach - 32) return background;
        Vector2 p = local.rotated(-rotation);
        if (!bins[bin(p.y) * (2 * bin_radius) + bin(p.x)].in_reach) return background;
        p += Vector2(warp->get_noise_2dv(p), warp->get_noise_2d(p.x + 1731, p.y - 517)) * warp_scale;
        double lagoon_influence = 0;
        for (auto &lagoon : lagoons)
            lagoon_influence = std::max(lagoon_influence, 1 - smooth(.8, 1.3, p.distance_to(lagoon.center) / lagoon.radius));
        // Outside lagoons the support vanishes at 3.5 ridge widths.
        double nearest = lagoon_influence > 0 ? 1e20 : ridge_limit, uplift = 0;
        for (const auto &[a, b, axis, length_squared] : nearby(p)) {
            double t = std::clamp(double((p - a.p).dot(axis)) / length_squared, 0.0, 1.0);
            double d = p.distance_to(a.p + axis * t) / mix(a.width, b.width, t);
            if (d * d > nearest * nearest + uplift_margin) continue;
            nearest = std::min(nearest, d);
            uplift = std::max(uplift, std::exp(-d * d * 1.65) * mix(a.height, b.height, t));
        }
        double support = std::max(1 - smooth(1.25, ridge_limit, nearest), lagoon_influence) *
                         (1 - smooth(reach * .86, reach - 32, radius));
        if (support <= 0)
            return background;
        double platform = -160 - std::abs(broad->get_noise_2dv(p * .32)) * 100;
        for (auto &lagoon : lagoons) {
            double d = p.distance_to(lagoon.center) / lagoon.radius;
            if (d < 1.2) {
                double basin = -35 - std::abs(erosion->get_noise_2dv(p * .55)) * 65;
                platform = mix(platform, basin, 1 - smooth(.8, 1.2, d));
            }
        }
        double texture = broad->get_noise_2dv(p) * 155 + erosion->get_noise_2dv(p) * 80 + grain->get_noise_2dv(p) * 18;
        texture *= mix(1, .35, lagoon_influence);
        double land = platform + uplift * (family == 3 ? 2.0 : 1.8) + texture;
        // Shared sinuous erosion cuts coves and branching inlets into the
        // highlands. It also continues below sea level through their channels.
        double incision = 1 - smooth(.035, .15, std::abs(erosion->get_noise_2dv(p * .7) - .15));
        land -= incision * (family == 3 ? 45 : 85);
        // A fracture only lowers the surface. Below the deepest possible
        // channel floor neither the warp nor the cell search can change it.
        constexpr double channel_floor = -42;
        if (land > channel_floor) {
            double width = 64 + 24 * scale;
            double distance = fracture(p);
            if (shore_erosion > 0 && distance < width + 225) {
                // Differential erosion along the valley wall. Resistant ribs
                // project as points while soft beds retreat into the island.
                // Carry each bend down the slope into the submerged channel.
                double bed = erosion->get_noise_2dv(p * .83 + Vector2(3841, -1079));
                double joints = grain->get_noise_2dv(p * .75 + Vector2(557, 911));
                double weakness = bed * .78 + joints * .45;
                double cove = smooth(-.08, .58, weakness);
                width += shore_erosion * (76 * cove + 29 * joints - 17);
            }
            land = std::min(land, channel_floor + smooth(width, width + 100, distance) * 270);
        }
        for (auto &gate : gateways) {
            Vector2 axis = gate[1] - gate[0];
            double t = std::clamp(double((p - gate[0]).dot(axis)) / double(axis.length_squared()), 0.0, 1.0);
            double d = p.distance_to(gate[0] + axis * t);
            land = mix(std::min(land, -110.0), land, smooth(65, 180, d));
        }
        if (family != 3 && composition == 0)
            land = mix(std::min(land, -240.0), land, smooth(1000, 1700, p.length()));
        if (composition == 1) {
            double crossing = (1 - smooth(300, 700, std::abs(p.x))) *
                              (1 - smooth(1100, 1700, std::abs(p.y)));
            land = mix(land, std::min(land, -420.0), crossing);
        }
        return mix(background, land, support);
    }
    Array groups(Vector2i origin) const {
        Array out;
        for (auto &ridge : ridges) {
            PackedVector2Array points;
            Vector2 middle;
            for (auto &point : ridge.points) {
                points.append(point.p.rotated(rotation));
                middle += point.p;
            }
            Dictionary group;
            group["center"] = origin + Vector2i((middle / ridge.points.size()).rotated(rotation).round());
            group["ridge"] = points;
            out.append(group);
        }
        return out;
    }
    Array waters(Vector2i origin) const {
        Array out;
        auto add = [&](const char *name, Vector2 point) {
            Dictionary value;
            value["kind"] = name;
            value["position"] = origin + Vector2i(point.rotated(rotation).round());
            out.append(value);
        };
        for (auto &lagoon : lagoons)
            add("lagoon", lagoon.center);
        if (family != 3 && composition == 0)
            add("inner_sea", Vector2());
        if (composition == 1)
            add("deep_crossing", Vector2());
        return out;
    }
};
} // namespace

namespace ew::geography {
double OceanField::background(Vector2i cell, int64_t seed) {
    // The seven layers are always sampled together. Resolve thread storage once.
    static thread_local struct {
        Square east, north, depth, shelf, ridge, trench, detail;
    } layer;
    Vector2 warp = Vector2(lattice<8192, 31>(cell, seed, layer.east) - .5, lattice<8192, 73>(cell, seed, layer.north) - .5) * 1800;
    Vector2i warped = cell + Vector2i(warp.round());
    double basin = 850 + lattice<16384, 101>(cell, seed, layer.depth) * 800 + lattice<4096, 211>(cell, seed, layer.shelf) * 240;
    double ridge = std::pow(std::max(0.0, 1 - std::abs(lattice<4096, 307>(warped, seed, layer.ridge) - .5) * 7), 2) * 420;
    double depth = 1 - std::abs(lattice<8192, 419>(warped, seed, layer.trench) - .43) * 18;
    double trench = depth > 0 ? std::pow(depth, 3) * 360 : 0;
    return -basin + ridge - trench + (lattice<256, 521>(cell, seed, layer.detail) - .5) * 28;
}
OceanField::OceanField(int64_t value, const Array &arches) : seed(value) {
    for (int i = 0; i < arches.size(); ++i) {
        Dictionary arch = arches[i];
        Region region;
        region.origin = arch["field_origin"];
        region.size = arch["field_size"];
        region.center = arch["center"];
        region.reach = arch["reach"];
        region.heights = arch["elevation"];
        region.features = arch["field_features"];
        // These read-only packed buffers stay owned by the region.
        if (region.size.x < 1 || region.size.y < 1 ||
            region.heights.size() != int64_t(region.size.x) * region.size.y ||
            region.features.size() != region.heights.size()) continue;
        region.elevation = region.heights.ptr();
        region.labels = region.features.ptr();
        region.detail = noise(int64_t(arch["seed"]) ^ 0x434f4153, 39, 2);
        regions.push_back(std::move(region));
    }
}
double OceanField::at(int64_t x, int64_t y) {
    Vector2i cell(x * grid_step, y * grid_step);
    for (auto &region : regions) {
        Vector2i local = cell - region.origin;
        if (Vector2(cell - region.center).length_squared() < region.reach * region.reach &&
            local.x >= 0 && local.y >= 0 && local.x / grid_step < region.size.x && local.y / grid_step < region.size.y)
            return region.elevation[(local.y / grid_step) * region.size.x + local.x / grid_step];
    }
    uint64_t key = (uint64_t(uint32_t(x)) << 32) | uint32_t(y);
    auto found = background_cache.find(key);
    if (found != background_cache.end())
        return found->second;
    double v = background(cell, seed);
    background_cache.emplace(key, v);
    return v;
}
int OceanField::identity(Vector2i cell, Vector2 offset) const {
    for (auto &region : regions) {
        Vector2i local = cell - region.origin;
        double u = double(local.x) + offset.x, v = double(local.y) + offset.y;
        if (u < 0 || v < 0 || u >= (region.size.x - 1) * grid_step || v >= (region.size.y - 1) * grid_step)
            continue;
        int x = int(u) / grid_step, y = int(v) / grid_step;
        // Attribute the interpolation apron to its strongest positive corner.
        // Islets can share chunks, so terrain identity is independent of domains.
        double tx = u / grid_step - x, ty = v / grid_step - y;
        double strongest = 0;
        int feature = 0;
        for (int dy = 0; dy < 2; ++dy)
            for (int dx = 0; dx < 2; ++dx) {
                int index = (y + dy) * region.size.x + x + dx;
                double weight = (dx ? tx : 1 - tx) * (dy ? ty : 1 - ty) * std::max(0.0f, region.elevation[index]);
                if (region.labels[index] && weight > strongest) {
                    strongest = weight;
                    feature = region.labels[index];
                }
            }
        return feature;
    }
    return 0;
}
double OceanField::interpolate(Vector2i cell, Vector2 offset, double *slope) {
    auto x = floor_div(cell.x, grid_step), y = floor_div(cell.y, grid_step);
    // Keep global addresses integral. Adding a float warp to a billion-tile
    // world coordinate would otherwise erase its sub-chunk precision.
    double u = double(cell.x - x * grid_step) + offset.x;
    double v = double(cell.y - y * grid_step) + offset.y;
    double tx = u / grid_step, ty = v / grid_step;
    if (offset != Vector2()) {
        auto ox = int64_t(std::floor(tx)), oy = int64_t(std::floor(ty));
        x += ox; y += oy;
        tx -= ox; ty -= oy;
    }
    Vector2i key(x, y);
    auto &patch = patches[(x & 3) + 4 * (y & 3)];
    if (!patch.valid || patch.cell != key) {
        double low = std::numeric_limits<double>::infinity(), high = -low;
        for (int row = 0; row < 4; ++row) {
            std::array<double, 4> values;
            for (int column = 0; column < 4; ++column) {
                values[column] = at(x + column - 1, y + row - 1);
                low = std::min(low, values[column]); high = std::max(high, values[column]);
            }
            patch.rows[row] = curve(values[0], values[1], values[2], values[3]);
        }
        patch.coastal = low <= 0 && high > 0;
        patch.cell = key;
        patch.valid = true;
    }
    const auto &rows = patch.rows;
    auto column = curve(evaluate(rows[0], tx), evaluate(rows[1], tx),
                        evaluate(rows[2], tx), evaluate(rows[3], tx));
    if (slope && patch.coastal)
        *slope = Vector2(mix(derivative(rows[1], tx), derivative(rows[2], tx), ty) / grid_step,
                            derivative(column, ty) / grid_step).length();
    return evaluate(column, ty);
}
double OceanField::warped_height(Vector2i cell, double complexity, Vector2 &offset) {
    double slope = -1; // Only mixed land/water patches have a coastal slope.
    double value = interpolate(cell, Vector2(), &slope);
    // Resample the landscape at a curved coordinate, rather than offsetting
    // its height with an estimated slope. Elevation AND island identity move
    // together across lattice lines, so there is no rectangular apron clip.
    // Two scales keep a broad bend from cancelling the underlying contour
    // into a long flat run. The displacement is bounded to twelve tiles per
    // axis; reservations cover it before any island is accepted.
    if (complexity > 0 && slope >= 0) {
        double distance = std::abs(value) / std::max(.7, slope);
        if (distance < 22)
            for (auto &region : regions) {
                Vector2i p = cell - region.origin;
                if (p.x >= 0 && p.y >= 0 && p.x < (region.size.x - 1) * grid_step && p.y < (region.size.y - 1) * grid_step) {
                    Vector2 local(cell - region.center);
                    double strength = 12 * complexity * (1 - smooth(10, 22, distance));
                    Vector2 broad(region.detail->get_noise_2dv(local),
                                  region.detail->get_noise_2dv(local + Vector2(371, -817)));
                    Vector2 fine(region.detail->get_noise_2dv(local * 2.6 + Vector2(113, -59)),
                                 region.detail->get_noise_2dv(local * 2.6 + Vector2(-257, 197)));
                    offset = (broad * .7 + fine * .3) * strength;
                    value = interpolate(cell, offset);
                    break;
                }
            }
    }
    return value;
}
OceanField::Surface OceanField::surface(Vector2i cell, double complexity) {
    Vector2 offset;
    double value = warped_height(cell, complexity, offset);
    return {value, identity(cell, offset)};
}
int OceanField::feature(Vector2i cell) { return surface(cell).feature; }
double OceanField::sample(Vector2i cell, double complexity) {
    Vector2 offset;
    return warped_height(cell, complexity, offset);
}
double OceanField::island_height(Vector2i cell, double complexity, int code) {
    Vector2 offset;
    double value = warped_height(cell, complexity, offset);
    return value <= -1.0 || identity(cell, offset) == code ? value : -1.0;
}
} // namespace ew::geography

// Reduce the *retained* regional surface. The raw uplift also contains
// oversized and rejected islands, which must never appear on a chart.
// The grid is vertex-centred. Integrate its cells with half weight at each
// boundary so adjacent charts and all powers of two share a world origin.
PackedByteArray TerrainKernel::overview_region(const Dictionary &region, int64_t stride) {
    using ew::geography::grid_step;
    const int64_t reach = region.get("reach", 0);
    const Vector2i center = region.get("center", Vector2i());
    const Vector2i origin = region.get("field_origin", Vector2i());
    const Vector2i size = region.get("field_size", Vector2i());
    const PackedFloat32Array elevation = region.get("elevation", PackedFloat32Array());
    if (stride < grid_step || stride > 1024 || (stride & (stride - 1)) ||
        reach < 1024 || reach > 6400 || size.x < 2 || size.y < 2 ||
        std::abs(int64_t(center.x)) + reach > 1000000000 || std::abs(int64_t(center.y)) + reach > 1000000000 ||
        int64_t(size.x) * size.y != elevation.size() ||
        origin.x != floor_div(center.x - reach, grid_step) * grid_step ||
        origin.y != floor_div(center.y - reach, grid_step) * grid_step)
        return {};
    const int x0 = floor_div(center.x - reach, stride), y0 = floor_div(center.y - reach, stride);
    const int width = floor_div(center.x + reach - 1, stride) + 1 - x0;
    const int height = floor_div(center.y + reach - 1, stride) + 1 - y0;
    const int pitch = stride / grid_step;
    const auto values = elevation.ptr();
    PackedByteArray data;
    data.resize(width * height * 4);
    data.fill(0);
    auto pixels = data.ptrw();
    for (int y = 0; y < height; ++y) {
        int row = (y0 + y) * pitch - origin.y / grid_step;
        for (int x = 0; x < width; ++x) {
            int col = (x0 + x) * pitch - origin.x / grid_step;
            double dry = 0, high = 0, depth = 0, total = 0;
            for (int j = std::max(0, row); j <= std::min(size.y - 1, row + pitch); ++j) {
                int wy = j == row || j == row + pitch ? 1 : 2;
                for (int i = std::max(0, col); i <= std::min(size.x - 1, col + pitch); ++i) {
                    int weight = wy * (i == col || i == col + pitch ? 1 : 2);
                    double h = values[j * size.x + i];
                    if (h > 0) {
                        high += h * weight;
                        dry += weight;
                    } else {
                        depth -= h * weight;
                    }
                    total += weight;
                }
            }
            if (total == 0) continue;
            // Blend depth back to the global basin at the edge of the survey.
            // Keep it independent of dry coverage. Shallow water is still water.
            double dx = (x0 + x + .5) * stride - center.x, dy = (y0 + y + .5) * stride - center.y;
            double weight = dry > 0 ? 1 : 1 - smooth(.77, .99, std::sqrt(dx * dx + dy * dy) / reach);
            auto pixel = pixels + (y * width + x) * 4;
            pixel[0] = dry > 0 ? uint8_t(std::min(255., high / dry * 1.5)) : 0;
            pixel[1] = uint8_t(std::round(255 * weight * std::sqrt(std::min(1., depth / (total * 2560.)))));
            pixel[2] = uint8_t(std::round(255 * weight));
            // At the coast the height ratio locates the crossing within the
            // cell. Pure land and pure sea remain exactly one and zero.
            double area = dry / total;
            if (dry > 0 && dry < total && stride < 64)
                area = mix(area, high / (high + depth), 8.0 / stride);
            pixel[3] = uint8_t(std::round(255 * area));
        }
    }
    return data;
}

Dictionary TerrainKernel::archipelago_geography(Vector2i center, int64_t reach, int64_t seed,
                                                 int64_t land_seed, double scale, int64_t family,
                                                 int64_t composition, double erosion) {
    std::unique_lock<std::recursive_mutex> resource_guard(ew::terrain_resource_mutex());
    using namespace ew::geography;
    if (reach < 1024 || reach > 6400 || !std::isfinite(scale) || scale < .25 || scale > 1 ||
        family < -1 || family > 3 || composition < -1 || composition > 3 ||
        !std::isfinite(erosion) || erosion < 0 || erosion > 1 ||
        std::abs(int64_t(center.x)) + reach > 1000000000 || std::abs(int64_t(center.y)) + reach > 1000000000)
        return {};
    Landform form(land_seed, scale, reach, family, composition, erosion);
    Vector2i origin(floor_div(center.x - reach, grid_step) * grid_step,
                    floor_div(center.y - reach, grid_step) * grid_step);
    Vector2i size((reach * 2 + grid_step - 1) / grid_step + 2, (reach * 2 + grid_step - 1) / grid_step + 2);
    const int count = size.x * size.y;
    PackedFloat32Array heights;
    heights.resize(count);
    auto values = heights.ptrw();
    std::vector<int> labels(count, -1), queue;
    // Each landform owns its noises. Only sample them and write to this
    // job's private buffer here. Keep resource binding and release serialized.
    resource_guard.unlock();
    for (int y = 0; y < size.y; ++y)
        for (int x = 0; x < size.x; ++x) {
            Vector2i p = origin + Vector2i(x, y) * grid_step;
            values[y * size.x + x] = form.height(Vector2(p - center), OceanField::background(p, seed));
        }
    resource_guard.lock();
    struct Component {
        int label;
        std::vector<int> cells, chunks;
        Rect2i bounds;
        Vector2i home;
        double area;
        bool habitable;
    };
    Vector2i chunk_origin(floor_div(origin.x, 32), floor_div(origin.y, 32));
    Vector2i chunk_size((size.x * grid_step + 31) / 32 + 2, (size.y * grid_step + 31) / 32 + 2);
    std::vector<int> chunk_labels(chunk_size.x * chunk_size.y, -1);
    std::vector<Component> components;
    for (int start = 0; start < count; ++start) {
        if (values[start] <= 0 || labels[start] >= 0)
            continue;
        int label = components.size(), x0 = start % size.x, y0 = start / size.x, x1 = x0, y1 = y0;
        queue.clear(); queue.push_back(start); labels[start] = label;
        for (size_t head = 0; head < queue.size(); ++head) {
            int cell = queue[head], x = cell % size.x, y = cell / size.x;
            x0 = std::min(x0, x); x1 = std::max(x1, x); y0 = std::min(y0, y); y1 = std::max(y1, y);
            for (auto next : {cell - 1, cell + 1, cell - size.x, cell + size.x})
                if (next >= 0 && next < count && !(next == cell - 1 && x == 0) && !(next == cell + 1 && x == size.x - 1) &&
                    values[next] > 0 && labels[next] < 0) {
                    labels[next] = label; queue.push_back(next);
                }
        }
        Vector2i local_center((x0 + x1) * grid_step / 2, (y0 + y1) * grid_step / 2);
        int radius = (std::max(x1 - x0, y1 - y0) * grid_step + 1) / 2 + 64;
        Rect2i bounds(origin + local_center - Vector2i(radius, radius), Vector2i(radius * 2 + 1, radius * 2 + 1));
        int best = start;
        double clearance = -std::numeric_limits<double>::infinity();
        for (auto cell : queue) {
            int x = cell % size.x, y = cell / size.x;
            double low = values[cell];
            for (int dy = -1; dy <= 1; ++dy)
                for (int dx = -1; dx <= 1; ++dx)
                    if (x + dx >= 0 && y + dy >= 0 && x + dx < size.x && y + dy < size.y)
                        low = std::min(low, double(values[(y + dy) * size.x + x + dx]));
            if (low > clearance || (low == clearance && values[cell] > values[best])) { clearance = low; best = cell; }
        }
        double area = queue.size() * grid_step * grid_step;
        std::unordered_set<int> chunk_set;
        for (int cell : queue) {
            Vector2i p = origin + Vector2i(cell % size.x, cell / size.x) * grid_step;
            // Interpolation, the bounded coordinate warp and smoothing stay
            // within this apron, even when a contour crosses a lattice cell.
            // The reservation follows the actual coast, including concave bays.
            Vector2i first(floor_div(p.x - 32, 32), floor_div(p.y - 32, 32));
            Vector2i last(floor_div(p.x + 32, 32), floor_div(p.y + 32, 32));
            for (int y = first.y; y <= last.y; ++y)
                for (int x = first.x; x <= last.x; ++x) {
                    Vector2i local = Vector2i(x, y) - chunk_origin;
                    if (local.x >= 0 && local.y >= 0 && local.x < chunk_size.x && local.y < chunk_size.y)
                        chunk_set.insert(local.y * chunk_size.x + local.x);
                }
        }
        std::vector<int> chunks(chunk_set.begin(), chunk_set.end());
        std::sort(chunks.begin(), chunks.end());
        components.push_back({label, queue, std::move(chunks), bounds,
                              origin + Vector2i(best % size.x, best / size.x) * grid_step,
                              area, area >= 6500 && clearance > 8});
    }
    // Select complete substantial islands with a generous water passage.
    // Tiny unclaimable islets do not compete for space or reserve chunks.
    // Rejected candidates disappear whole; no coast is cut at a chunk edge.
    // The 48-tile apron allows interpolation, fine noise and coast smoothing.
    constexpr int passage_tiles = 96, clearance_tiles = passage_tiles + 48;
    std::vector<Vector2i> clearance_offsets;
    for (int y = -clearance_tiles / grid_step; y <= clearance_tiles / grid_step; ++y)
        for (int x = -clearance_tiles / grid_step; x <= clearance_tiles / grid_step; ++x)
            if ((x * x + y * y) * grid_step * grid_step <= clearance_tiles * clearance_tiles)
                clearance_offsets.emplace_back(x, y);
    std::vector<uint8_t> blocked(count, 0);
    std::vector<int> order(components.size());
    std::iota(order.begin(), order.end(), 0);
    std::stable_sort(order.begin(), order.end(), [&](int a, int b) { return components[a].area > components[b].area; });
    std::vector<int> accepted;
    int homes = 0, rejected_spacing = 0;
    for (int index : order) {
        auto &c = components[index];
        if (c.area < 256 || c.bounds.size.x > 961 || Vector2(c.bounds.get_center() - center).length() + c.bounds.size.x * .71 > reach - 32)
            continue;
        bool fits = true;
        if (c.habitable)
            for (int cell : c.cells)
                if (blocked[cell]) { fits = false; break; }
        if (!fits) {
            ++rejected_spacing;
            continue;
        }
        if (c.habitable) {
            for (int cell : c.cells) {
                int x = cell % size.x, y = cell / size.x;
                for (auto offset : clearance_offsets) {
                    int nx = x + offset.x, ny = y + offset.y;
                    if (nx >= 0 && ny >= 0 && nx < size.x && ny < size.y)
                        blocked[ny * size.x + nx] = 1;
                }
            }
            for (int chunk : c.chunks)
                chunk_labels[chunk] = c.label;
        }
        accepted.push_back(index);
        homes += c.habitable;
    }
    // Prefer a useful, moderately sized home near the center for the first
    // player. Larger landmark islands retain their own identities and domains.
    std::stable_sort(accepted.begin(), accepted.end(), [&](int a, int b) {
        auto score = [&](int i) {
            auto &c = components[i];
            return (c.habitable ? 0.0 : 1e9) + std::abs(std::log(std::max(1.0, c.area) / 18000)) * 1800 +
                   Vector2(c.home - center).length();
        };
        return score(a) < score(b);
    });
    std::vector<bool> keep(components.size(), false);
    Array landforms, islands;
    std::vector<int> codes(components.size(), 0), domains(components.size(), 0);
    for (int index : accepted) {
        auto &c = components[index]; keep[c.label] = true;
        codes[c.label] = landforms.size() + 1;
        domains[c.label] = c.habitable ? islands.size() + 1 : 0;
        Dictionary island;
        island["bounds"] = c.bounds;
        island["center"] = c.home;
        island["radius"] = c.bounds.size.x / 2;
        island["habitable"] = c.habitable;
        island["code"] = codes[c.label];
        island["domain_code"] = domains[c.label];
        island["land_samples"] = int(c.cells.size());
        Array chunks;
        for (int chunk : c.chunks)
            chunks.append(chunk_origin + Vector2i(chunk % chunk_size.x, chunk / chunk_size.x));
        island["chunks"] = chunks;
        landforms.append(island);
        if (c.habitable)
            islands.append(island);
    }
    for (int i = 0; i < count; ++i)
        if (values[i] > 0 && (labels[i] < 0 || !keep[labels[i]]))
            values[i] = -std::max(4.0f, values[i]);
    // A removed candidate or a barely submerged ridge must not leave a bright
    // phantom island. Retain relief, but drown unsupported shoals smoothly into
    // the surrounding shelf. Accepted islets protect their coasts too.
    PackedByteArray retained_land;
    retained_land.resize(count);
    auto retained = retained_land.ptrw();
    for (int i = 0; i < count; ++i)
        retained[i] = values[i] > 0;
    auto shore_distance = distance_grid(size, retained_land, 6);
    for (int i = 0; i < count; ++i)
        if (values[i] <= 0 && values[i] > -128) {
            double submergence = 64 * smooth(2, 6, shore_distance[i]);
            submergence *= 1 - smooth(64, 128, -values[i]);
            values[i] = -std::hypot(values[i], submergence);
        }
    Dictionary out;
    out["family"] = form.family;
    out["composition"] = form.composition;
    out["field_origin"] = origin;
    out["field_size"] = size;
    out["elevation"] = heights;
    PackedInt32Array field_features;
    field_features.resize(count);
    auto features = field_features.ptrw();
    for (int i = 0; i < count; ++i)
        features[i] = labels[i] >= 0 ? codes[labels[i]] : 0;
    out["field_features"] = field_features;
    PackedInt32Array chunk_domains;
    chunk_domains.resize(chunk_labels.size());
    auto owners = chunk_domains.ptrw();
    for (size_t i = 0; i < chunk_labels.size(); ++i)
        owners[i] = chunk_labels[i] >= 0 ? domains[chunk_labels[i]] : 0;
    out["chunk_origin"] = chunk_origin;
    out["chunk_size"] = chunk_size;
    out["chunk_domains"] = chunk_domains;
    out["landforms"] = landforms;
    out["islands"] = islands;
    out["groups"] = form.groups(center);
    out["waters"] = form.waters(center);
    out["raw_components"] = int(components.size());
    out["home_count"] = homes;
    out["minimum_passage"] = passage_tiles;
    out["rejected_spacing"] = rejected_spacing;
    out["center"] = center;
    out["reach"] = reach;
    out["seed"] = land_seed;
    return out;
}
