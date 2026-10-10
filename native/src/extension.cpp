#include "extension.hpp"
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
using namespace godot;
void ClusterKernel::_bind_methods() {
    ClassDB::bind_method(D_METHOD("start", "configuration"), &ClusterKernel::start);
    ClassDB::bind_method(D_METHOD("submit", "request"), &ClusterKernel::submit);
    ClassDB::bind_method(D_METHOD("poll"), &ClusterKernel::poll);
    ClassDB::bind_method(D_METHOD("stop"), &ClusterKernel::stop);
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
    ClassDB::bind_method(D_METHOD("archipelago_geography", "center", "reach", "seed", "land_seed", "scale",
                                  "family", "composition"),
                         &TerrainKernel::archipelago_geography, DEFVAL(-1), DEFVAL(-1));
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
    ClassDB::bind_method(D_METHOD("land_mask", "heights"), &TerrainKernel::land_mask);
    ClassDB::bind_method(D_METHOD("shore_band", "size", "land", "seeds", "widths"), &TerrainKernel::shore_band);
    ClassDB::bind_method(D_METHOD("smooth_land", "size", "land"), &TerrainKernel::smooth_land);
    ClassDB::bind_method(D_METHOD("finish_land", "heights", "land", "ids", "main"),
                         &TerrainKernel::finish_land);
    ClassDB::bind_method(D_METHOD("land_topology", "size", "land", "center"), &TerrainKernel::land_topology);
    ClassDB::bind_method(D_METHOD("ocean_grid", "size", "land"), &TerrainKernel::ocean_grid);
    ClassDB::bind_method(D_METHOD("coast_profile_grid", "size", "heights", "land", "ocean", "radius"),
                         &TerrainKernel::coast_profile_grid);
}
static void initialize(ModuleInitializationLevel level) {
    if (level != MODULE_INITIALIZATION_LEVEL_SCENE)
        return;
    ClassDB::register_class<ClusterKernel>();
    ClassDB::register_class<TerrainKernel>();
}
extern "C" GDExtensionBool GDE_EXPORT endless_world_init(GDExtensionInterfaceGetProcAddress api,
                                                         GDExtensionClassLibraryPtr library,
                                                         GDExtensionInitialization *init) {
    GDExtensionBinding::InitObject binding(api, library, init);
    binding.register_initializer(initialize);
    binding.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return binding.init();
}
