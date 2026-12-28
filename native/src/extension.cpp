#include "extension.hpp"
#include "content_rules.hpp"
#include <godot_cpp/classes/a_star_grid2d.hpp>
#include <godot_cpp/classes/fast_noise_lite.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
using namespace godot;
void ClusterKernel::_bind_methods() {
    ClassDB::bind_static_method("ClusterKernel", D_METHOD("content_fingerprint"), &ClusterKernel::content_fingerprint);
    ClassDB::bind_method(D_METHOD("start", "configuration"), &ClusterKernel::start);
    ClassDB::bind_method(D_METHOD("submit", "request"), &ClusterKernel::submit);
    ClassDB::bind_method(D_METHOD("poll"), &ClusterKernel::poll);
    ClassDB::bind_method(D_METHOD("stop"), &ClusterKernel::stop);
}
String ClusterKernel::content_fingerprint() {
    return String(ew::CONTENT_FINGERPRINT);
}
Dictionary ClusterKernel::start(const String &value) {
    try {
        runtime.start(ew::Json::parse(value.utf8().get_data()));
        Dictionary result;
        result["ok"] = true;
        return result;
    } catch (const std::exception &e) {
        auto error = ew::failure(e);
        Dictionary result;
        result["ok"] = false;
        result["code"] = String(error["code"].get<std::string>().c_str());
        result["error"] = String(e.what());
        return result;
    }
}
bool ClusterKernel::submit(const String &value) {
    try {
        return runtime.submit(ew::Json::parse(value.utf8().get_data()));
    } catch (const std::exception &) {
        return false;
    }
}
Array ClusterKernel::poll() {
    Array out;
    for (const auto &v : runtime.poll())
        out.append(String(v.dump().c_str()));
    return out;
}
void ClusterKernel::stop() {
    runtime.stop();
}
void TerrainKernel::_bind_methods() {
    ClassDB::bind_static_method("TerrainKernel", D_METHOD("trail_curve", "start", "first", "second", "end"),
            &TerrainKernel::trail_curve);
    ClassDB::bind_static_method("TerrainKernel", D_METHOD("road_costs", "side", "land", "terrain",
            "walkable", "center", "clearance", "noise"), &TerrainKernel::road_costs);
    ClassDB::bind_static_method("TerrainKernel", D_METHOD("prepare_road_grid", "grid", "side", "costs"),
            &TerrainKernel::prepare_road_grid);
    ClassDB::bind_method(D_METHOD("archipelago_geography", "center", "reach", "seed", "land_seed", "scale",
                                  "family", "composition", "erosion"),
                         &TerrainKernel::archipelago_geography, DEFVAL(-1), DEFVAL(-1), DEFVAL(1.0));
    ClassDB::bind_method(D_METHOD("elevation_grid", "origin", "size", "seed", "arches", "stride"),
                         &TerrainKernel::elevation_grid, DEFVAL(1));
    ClassDB::bind_method(D_METHOD("feature_grid", "origin", "size", "arches", "stride"),
                         &TerrainKernel::feature_grid, DEFVAL(1));
    ClassDB::bind_method(D_METHOD("seabed_grid", "origin", "size", "seed", "arches", "stride"),
                         &TerrainKernel::seabed_grid, DEFVAL(1));
    ClassDB::bind_method(D_METHOD("distance_grid", "size", "sources", "radius"),
                         &TerrainKernel::distance_grid);
    ClassDB::bind_method(D_METHOD("partition_grid", "size", "reservations", "islands", "mask"),
                         &TerrainKernel::partition_grid);
    ClassDB::bind_method(D_METHOD("island_grid", "recipe", "seed", "arches", "complexity"),
                         &TerrainKernel::island_grid);
    ClassDB::bind_method(D_METHOD("compose_island_grid", "origin", "size", "base", "features", "bounds",
                                  "code", "heights", "ocean", "stride"),
                         &TerrainKernel::compose_island_grid, DEFVAL(1));
    ClassDB::bind_method(D_METHOD("land_chunks", "origin", "size", "heights"), &TerrainKernel::land_chunks);
    ClassDB::bind_method(D_METHOD("materialize_island", "side", "land", "ocean"), &TerrainKernel::materialize_island);
    ClassDB::bind_method(D_METHOD("island_relief", "side", "coords", "heights"), &TerrainKernel::island_relief);
    ClassDB::bind_method(D_METHOD("land_mask", "heights"), &TerrainKernel::land_mask);
    ClassDB::bind_method(D_METHOD("shore_band", "size", "land", "seeds", "widths"), &TerrainKernel::shore_band);
    ClassDB::bind_method(D_METHOD("shore_surveys", "width", "land", "heights", "shores"), &TerrainKernel::shore_surveys);
    ClassDB::bind_method(D_METHOD("smooth_land", "size", "land"), &TerrainKernel::smooth_land);
    ClassDB::bind_method(D_METHOD("finish_land", "heights", "land", "ids", "main"),
                         &TerrainKernel::finish_land);
    ClassDB::bind_method(D_METHOD("land_topology", "size", "land", "center"), &TerrainKernel::land_topology);
    ClassDB::bind_method(D_METHOD("ocean_grid", "size", "land"), &TerrainKernel::ocean_grid);
    ClassDB::bind_method(D_METHOD("island_shelf", "heights"), &TerrainKernel::island_shelf);
    ClassDB::bind_method(D_METHOD("coast_profile_grid", "size", "heights", "land", "ocean", "radius"),
                         &TerrainKernel::coast_profile_grid);
    ClassDB::bind_method(D_METHOD("water_fields", "coords", "chunks", "survey"), &TerrainKernel::water_fields,
                         DEFVAL(PackedFloat32Array()));
    ClassDB::bind_method(D_METHOD("seabed_tiles", "surface", "heights", "ponds"), &TerrainKernel::seabed_tiles);
    ClassDB::bind_method(D_METHOD("domain_envelope", "size", "owners", "coast", "depths",
                                  "coastal_reach", "shelf_reach", "shelf_depth", "closing_radius"),
                         &TerrainKernel::domain_envelope);
    ClassDB::bind_method(D_METHOD("project_mesh", "source", "mode"),
                         &TerrainKernel::project_mesh);
    ClassDB::bind_method(D_METHOD("canopy_field", "roots", "origin", "halo", "layers", "margin", "width"),
                         &TerrainKernel::canopy_field);
    ClassDB::bind_method(D_METHOD("contact_masks", "templates", "poses", "pixels", "margin", "stride", "ground_scale"),
                         &TerrainKernel::contact_masks);
    ClassDB::bind_method(D_METHOD("stamp_masks", "size", "masks", "stamps"), &TerrainKernel::stamp_masks);
    ClassDB::bind_static_method("TerrainKernel", D_METHOD("island_landscape", "cell", "seed", "height", "coast", "pool"),
                                &TerrainKernel::island_landscape);
    ClassDB::bind_method(D_METHOD("habitat_fields", "coords", "chunks", "map_size", "overview"), &TerrainKernel::habitat_fields, DEFVAL(false));
    ClassDB::bind_method(D_METHOD("habitat_samples", "base", "seed", "leaf_volume", "fields"), &TerrainKernel::habitat_samples);
    ClassDB::bind_method(D_METHOD("habitat_layout", "base", "seed", "leaf_volume", "fields", "samples", "trails"), &TerrainKernel::habitat_layout);
    ClassDB::bind_method(D_METHOD("habitat_noise", "point", "salt", "period", "seed"), &TerrainKernel::habitat_noise);
    ClassDB::bind_static_method("TerrainKernel", D_METHOD("room_bounce", "links", "sources", "covered", "steps", "outside"),
                                &TerrainKernel::room_bounce);
    ClassDB::bind_static_method("TerrainKernel", D_METHOD("roof_shelter", "pixels", "boxes"), &TerrainKernel::roof_shelter);
    ClassDB::bind_method(D_METHOD("habitat_sites", "base", "salt", "halo", "nest_period", "tiles", "plants", "kinds", "coast", "pools", "banks", "bodies"), &TerrainKernel::habitat_sites);
    ClassDB::bind_method(D_METHOD("habitat_texture", "origin", "kinds", "slopes", "coverage", "compact"), &TerrainKernel::habitat_texture);
    ClassDB::bind_method(D_METHOD("overview_raster", "origin", "size", "stride", "known", "chunks", "ownerships", "heights", "procedural"),
                         &TerrainKernel::overview_raster);
    ClassDB::bind_method(D_METHOD("overview_shores", "size", "land", "ocean"), &TerrainKernel::overview_shores);
    ClassDB::bind_method(D_METHOD("vegetation_proposals", "source", "noise", "chunks", "supports"),
                         &TerrainKernel::vegetation_proposals);
    ClassDB::bind_method(D_METHOD("plant_woodland", "source", "cells", "tiles", "mature"),
                         &TerrainKernel::plant_woodland);
    ClassDB::bind_method(D_METHOD("soil_fields", "side", "land", "ocean", "ids", "reaches", "noise"),
                         &TerrainKernel::soil_fields);
    ClassDB::bind_method(D_METHOD("mud_patches", "side", "land", "ids", "moisture", "limits", "center",
                                 "clearing", "minimum"), &TerrainKernel::mud_patches);
    ClassDB::bind_static_method("TerrainKernel", D_METHOD("overview_ground", "terrain", "kinds", "relief", "palette", "ground_scale"),
                                &TerrainKernel::overview_ground);
    ClassDB::bind_static_method("TerrainKernel", D_METHOD("overview_canopy", "base", "roots", "scale"),
                                &TerrainKernel::overview_canopy);
    ClassDB::bind_method(D_METHOD("overview_stand", "source", "noise", "palette"), &TerrainKernel::overview_stand);
    ClassDB::bind_method(D_METHOD("overview_preview", "origin", "size", "stride", "seed", "regions", "settings", "tree_scale"), &TerrainKernel::overview_preview);
    ClassDB::bind_method(D_METHOD("overview_region", "region", "stride"), &TerrainKernel::overview_region);
    ClassDB::bind_method(D_METHOD("overview_contours", "size", "rgba", "corner", "stride", "divisions", "seed", "regions", "complexity"),
                         &TerrainKernel::overview_contours);
}
static void initialize(ModuleInitializationLevel level) {
    if (level != MODULE_INITIALIZATION_LEVEL_SCENE)
        return;
    ClassDB::register_class<ClusterKernel>();
    ClassDB::register_class<TerrainKernel>();
    ClassDB::register_class<ChunkMeshBuffer>();
}
extern "C" GDExtensionBool GDE_EXPORT endless_world_init(GDExtensionInterfaceGetProcAddress api,
                                                         GDExtensionClassLibraryPtr library,
                                                         GDExtensionInitialization *init) {
    GDExtensionBinding::InitObject binding(api, library, init);
    binding.register_initializer(initialize);
    binding.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return binding.init();
}
