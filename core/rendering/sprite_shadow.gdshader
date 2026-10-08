shader_type spatial;
render_mode cull_disabled, unshaded;

#include "res://core/rendering/foliage_wind.gdshaderinc"
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
uniform bool animated_sprite = false;
uniform vec2 shadow_right = vec2(1.0, 0.0);
varying flat vec4 bounds;
varying flat vec2 root;

void vertex() {
	bounds = INSTANCE_CUSTOM;
	root = presentation_point(vec2(MODEL_MATRIX[3].x, MODEL_MATRIX[3].z / 1.2207745888 - 1.0));
	// Face the light's horizontal direction: branch silhouettes keep casting
	// shadows when the sun crosses the camera's plane, unlike a fixed card.
	float side = VERTEX.x;
	VERTEX.x = side * shadow_right.x;
	VERTEX.z = side * shadow_right.y / 1.2207745888;
}

void fragment() {
	vec2 texel = 1.0 / vec2(textureSize(atlas, 0));
	vec2 uv = clamp(bounds.xy + UV * bounds.zw, bounds.xy + texel * 0.5, bounds.xy + bounds.zw - texel * 0.5);
	if (animated_sprite && environmental_animation) {
		float wind = foliage_wind(root, 0.0).x;
		float frame = abs(wind) < 0.12 ? 0.0 : (wind < 0.0 ? (abs(wind) > 0.3 ? 2.0 : 1.0) : (wind > 0.3 ? 6.0 : 5.0));
		uv.y += frame * bounds.w;
	}
	if (texture(atlas, uv).a < 0.5) { discard; }
	ALBEDO = vec3(1.0);
}
