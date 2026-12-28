#pragma once
#include <algorithm>
#include <cmath>
#include <godot_cpp/classes/fast_noise_lite.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/vector4.hpp>

namespace ew::woodland {
inline double smooth(double a, double b, double v) {
    double t = std::clamp((v - a) / (b - a), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}
inline double mix(double a, double b, double t) {
    return a + (b - a) * t;
}

// The regional map samples at a coarser interval. It shares the same warp,
// forest edges and gaps as individual tree proposals on the island.
struct Stand {
    const godot::Ref<godot::FastNoiseLite> *fields;
    double warp, rainforest, gain;
    godot::Vector4 edges;
    bool regional;
    Stand(const godot::Dictionary &source, const godot::Ref<godot::FastNoiseLite> *noise)
        : fields(noise), warp(double(source["forest_scale"]) * .16),
          rainforest(source.get("rainforest", 0.0)), gain(source.get("stand_gain", 1.0)),
          edges(source.get("rainforest_edges", godot::Vector4(-.42, .08, .18, .42))),
          regional(source.get("regional", false)) {}

    double density(godot::Vector2 pos, double suitability) const {
        using godot::Vector2;
        Vector2 offset = Vector2(fields[3]->get_noise_2dv(pos), fields[4]->get_noise_2dv(pos)) * warp;
        Vector2 sample = pos + offset;
        double stand = fields[0]->get_noise_2dv(sample) * .72 + fields[1]->get_noise_2dv(sample) * .28;
        double habitat = stand - std::max(0.0, 1 - suitability) * .22;
        double gap = fields[2]->get_noise_2dv(sample);
        double edge = smooth(-.18, .24, habitat), opening = smooth(.04, .30, gap);
        if (!regional)
            return .008 + .992 * std::pow(edge, 1.35) * (1 - .97 * opening);
        edge = mix(edge, smooth(edges.x, edges.y, habitat), rainforest);
        opening = mix(opening, smooth(edges.z, edges.w, gap), rainforest);
        return .0015 + gain * std::pow(edge, mix(2.2, 1.15, rainforest)) * (1 - .99 * opening);
    }
};
} // namespace ew::woodland
