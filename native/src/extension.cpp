#include "extension.hpp"
#include "content_rules.hpp"
#include <godot_cpp/classes/a_star_grid2d.hpp>
#include <godot_cpp/classes/fast_noise_lite.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
using namespace godot;
void RenderKernel::_bind_methods() {
    ClassDB::bind_method(D_METHOD("map_fields", "area", "stride", "pages"), &RenderKernel::map_fields);
    ClassDB::bind_method(D_METHOD("water_fields", "coords", "chunks", "survey"), &RenderKernel::water_fields,
                         DEFVAL(PackedFloat32Array()));
    ClassDB::bind_method(D_METHOD("seabed_tiles", "surface", "heights", "ponds"), &RenderKernel::seabed_tiles);
    ClassDB::bind_method(D_METHOD("project_mesh", "source", "mode"),
                         &RenderKernel::project_mesh);
    ClassDB::bind_method(D_METHOD("canopy_field", "roots", "origin", "halo", "layers", "margin", "width"),
                         &RenderKernel::canopy_field);
    ClassDB::bind_method(D_METHOD("contact_masks", "templates", "poses", "pixels", "margin", "stride", "ground_scale"),
                         &RenderKernel::contact_masks);
    ClassDB::bind_method(D_METHOD("stamp_masks", "size", "masks", "stamps"), &RenderKernel::stamp_masks);
    ClassDB::bind_static_method("RenderKernel", D_METHOD("island_landscape", "cell", "seed", "height", "coast", "pool"),
                                &RenderKernel::island_landscape);
    ClassDB::bind_method(D_METHOD("habitat_fields", "coords", "chunks", "map_size", "overview"), &RenderKernel::habitat_fields, DEFVAL(false));
    ClassDB::bind_method(D_METHOD("habitat_samples", "base", "seed", "leaf_volume", "fields"), &RenderKernel::habitat_samples);
    ClassDB::bind_method(D_METHOD("habitat_layout", "base", "seed", "leaf_volume", "fields", "samples", "trails"), &RenderKernel::habitat_layout);
    ClassDB::bind_method(D_METHOD("habitat_noise", "point", "salt", "period", "seed"), &RenderKernel::habitat_noise);
    ClassDB::bind_static_method("RenderKernel", D_METHOD("room_bounce", "links", "sources", "covered", "steps", "outside"),
                                &RenderKernel::room_bounce);
    ClassDB::bind_static_method("RenderKernel", D_METHOD("roof_shelter", "pixels", "boxes"), &RenderKernel::roof_shelter);
    ClassDB::bind_method(D_METHOD("habitat_sites", "base", "salt", "halo", "nest_period", "tiles", "plants", "kinds", "coast", "pools", "banks", "bodies"), &RenderKernel::habitat_sites);
    ClassDB::bind_method(D_METHOD("habitat_texture", "origin", "kinds", "slopes", "coverage", "compact"), &RenderKernel::habitat_texture);
    ClassDB::bind_method(D_METHOD("overview_raster", "origin", "size", "stride", "known", "chunks", "bins", "heights", "streamed"),
                         &RenderKernel::overview_raster);
    ClassDB::bind_static_method("RenderKernel", D_METHOD("overview_ground", "terrain", "kinds", "relief", "palette", "ground_scale"),
                                &RenderKernel::overview_ground);
    ClassDB::bind_static_method("RenderKernel", D_METHOD("overview_canopy", "base", "roots", "scale"),
                                &RenderKernel::overview_canopy);
    ClassDB::bind_method(D_METHOD("overview_contours", "size", "heights"),
                         &RenderKernel::overview_contours);
}
static void initialize(ModuleInitializationLevel level) {
    if (level != MODULE_INITIALIZATION_LEVEL_SCENE)
        return;
    ClassDB::register_class<RenderKernel>();
    ClassDB::register_class<ChunkMeshBuffer>();
}
extern "C" GDExtensionBool GDE_EXPORT endless_render_init(GDExtensionInterfaceGetProcAddress api,
                                                         GDExtensionClassLibraryPtr library,
                                                         GDExtensionInitialization *init) {
    GDExtensionBinding::InitObject binding(api, library, init);
    binding.register_initializer(initialize);
    binding.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return binding.init();
}
