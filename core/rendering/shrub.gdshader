shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled;

#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/pixel_palette.gdshaderinc"
uniform bool foliage_lighting = true;
uniform int environment_debug = 0;
varying flat float leaf;
varying flat float variety;
varying flat float leaf_tone;

void vertex() {
	// These are scalar material tags, so keep them out of colour conversion.
	leaf = UV.y;
	leaf_tone = UV.x;
	variety = INSTANCE_CUSTOM.z;
	float angle = (variety - 0.5) * 0.8;
	VERTEX.xz = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle))) * VERTEX.xz;
	NORMAL.xz = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle))) * NORMAL.xz;
	vec2 wind = foliage_wind(INSTANCE_CUSTOM.xy, 0.0);
	float bend = VERTEX.y * VERTEX.y * leaf;
	VERTEX.x += wind.x * 0.8 * bend / length(MODEL_MATRIX[0].xyz);
	VERTEX.z += wind.y * 0.9 * bend / length(MODEL_MATRIX[2].xyz);
}

void fragment() {
	vec3 color = variety > 0.65 ? vec3(0.37, 0.54, 0.31) : vec3(0.35, 0.51, 0.30);
	if (leaf < 0.5) { color = vec3(0.36, 0.30, 0.20); }
	ALBEDO = preserve_atlas_palette(color * leaf_tone);
	ROUGHNESS = 1.0;
	if (environment_debug > 0) { ALBEDO = vec3(1.0); }
}

void light() {
	float lit = foliage_lighting ? step(0.55, ATTENUATION) : 1.0;
	float facing = dot(NORMAL, LIGHT);
	float tone = facing > 0.70 ? 1.14 : (facing > 0.25 ? 1.0 : 0.78);
	DIFFUSE_LIGHT = mix(vec3(0.48, 0.58, 0.62), vec3(tone), lit);
	if (environment_debug == 1) { DIFFUSE_LIGHT = vec3(1.0 - lit); }
}
