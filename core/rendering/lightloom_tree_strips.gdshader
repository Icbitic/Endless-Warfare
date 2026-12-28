shader_type spatial;
render_mode specular_disabled, ambient_light_disabled, cull_disabled, skip_vertex_transform;
#define LIGHTLOOM_CACHED_RECEIVING
#define LIGHTLOOM_PAINT_STRIPS
#include "res://core/rendering/lightloom_tree.gdshaderinc"
