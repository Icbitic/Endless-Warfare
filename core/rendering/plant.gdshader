shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled, depth_draw_always;

#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/pixel_palette.gdshaderinc"
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
uniform bool foliage_lighting = true;
uniform int environment_debug = 0;
varying flat vec4 atlas_bounds;
varying flat vec4 motion;
varying float pixel_height;

void vertex() {
	atlas_bounds = CUSTOM0;
	motion = CUSTOM1;
	pixel_height = VERTEX.y * 0.573576436;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	vec2 texel = 1.0 / vec2(textureSize(atlas, 0));
	vec2 index = floor((UV - atlas_bounds.xy) / texel + vec2(0.001));
	vec2 safe_uv = clamp(atlas_bounds.xy + (index + 0.5) * texel, atlas_bounds.xy + texel * 0.5, atlas_bounds.zw - texel * 0.5);
	if (environmental_animation && motion.z > 0.0) {
		vec2 size = (atlas_bounds.zw - atlas_bounds.xy) / texel;
		float wind = foliage_wind(motion.xy + vec2(size.x * 0.5, size.y - 1.0), 0.0).x;
		float frame = abs(wind) < 0.12 ? 0.0 : (wind < 0.0 ? (abs(wind) > 0.3 ? 2.0 : 1.0) : (wind > 0.3 ? 6.0 : 5.0));
		safe_uv.y += frame * motion.z;
	}
	vec4 pixel = texture(atlas, safe_uv);
	if (pixel.a < 0.001) { discard; }
	ALBEDO = preserve_atlas_palette(pixel.rgb);
	ALPHA = pixel.a;
	ROUGHNESS = 1.0;
	if (environment_debug > 0) { ALBEDO = vec3(1.0); }
}

void light() {
	float lit = foliage_lighting ? step(0.55, ATTENUATION) : 1.0;
	DIFFUSE_LIGHT = mix(vec3(0.48, 0.58, 0.62), vec3(1.0), lit);
	if (environment_debug == 1) { DIFFUSE_LIGHT = vec3(1.0 - lit); }
	if (environment_debug == 2) { DIFFUSE_LIGHT = vec3(pixel_height / 16.0, 0.0, 1.0); }
}
