uniform sampler2D canopy_neighbour_field : filter_nearest, repeat_disable;
uniform bool canopy_local_shadows = true;
uniform bool directional_shadows_enabled = true;
varying flat float canopy_neighbour_visibility;

#include "res://core/rendering/canopy_trace.gdshaderinc"
