shader_type spatial;
#include "res://core/rendering/shadow_grid.gdshaderinc"
render_mode cull_disabled, unshaded;

uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
uniform vec2 shadow_right = vec2(1.0, 0.0);
varying flat vec4 bounds;

void vertex() {
	bounds = INSTANCE_CUSTOM;
	// Face the light's horizontal direction: branch silhouettes keep casting
	// shadows when the sun crosses the camera's plane, unlike a fixed card.
	float side = VERTEX.x;
	VERTEX.x = side * shadow_right.x;
	VERTEX.z = side * shadow_right.y / 1.2207745888;
	POSITION = shadow_position(MODEL_MATRIX * vec4(VERTEX, 1.0), VIEW_MATRIX, PROJECTION_MATRIX);
}

void fragment() {
	vec2 atlas_size = vec2(textureSize(atlas, 0));
	vec2 frame_size = floor(bounds.zw * atlas_size + vec2(0.5));
	ivec2 pixel = ivec2(clamp(floor(UV * frame_size + vec2(0.001)), vec2(0.0), frame_size - 1.0));
	ivec2 origin = ivec2(floor(bounds.xy * atlas_size + vec2(0.5)));
	if (texelFetch(atlas, origin + pixel, 0).a < 0.5) { discard; }
	ALBEDO = vec3(1.0);
}
