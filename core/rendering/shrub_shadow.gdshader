shader_type spatial;
#include "res://core/rendering/shadow_grid.gdshaderinc"
render_mode cull_disabled, unshaded;

uniform sampler2D shrub_atlas : filter_nearest, repeat_disable;
uniform vec2 shadow_right = vec2(1.0, 0.0);
varying flat float shape;

void vertex() {
	shape = INSTANCE_CUSTOM.w;
	if (INSTANCE_CUSTOM.z > 0.5) { UV.x = 1.0 - UV.x; }
	float side = VERTEX.x;
	VERTEX.x = side * shadow_right.x;
	VERTEX.z = side * shadow_right.y / 1.2207745888;
	POSITION = shadow_position(MODEL_MATRIX * vec4(VERTEX, 1.0), VIEW_MATRIX, PROJECTION_MATRIX);
}

void fragment() {
	ivec2 size = textureSize(shrub_atlas, 0);
	ivec2 pixel = ivec2(clamp(floor(UV * float(size.y)), vec2(0.0), vec2(float(size.y - 1))));
	if (texelFetch(shrub_atlas, pixel + ivec2(int(shape) * size.y, 0), 0).a < 0.5) { discard; }
	ALBEDO = vec3(1.0);
}
