shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled, depth_draw_always;

#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/pixel_palette.gdshaderinc"
#include "res://core/rendering/terrain_patterns.gdshaderinc"
#include "res://core/rendering/object_light.gdshaderinc"
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
uniform sampler2D surface_atlas : filter_nearest, repeat_disable;
uniform bool foliage_lighting = true;
uniform int environment_debug = 0;
varying flat vec4 atlas_bounds;
varying float pixel_height;
varying float object_surface;
varying vec3 object_pigment;

void vertex() {
	atlas_bounds = CUSTOM0;
	pixel_height = VERTEX.y * 0.573576436;
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	LIGHT_VERTEX = shadow_probe(VERTEX, VIEW_MATRIX, INV_VIEW_MATRIX);
	world_reflected = vec4(0.0);
	vec2 texel = 1.0 / vec2(textureSize(atlas, 0));
	vec2 index = floor((UV - atlas_bounds.xy) / texel + vec2(0.001));
	vec2 safe_uv = clamp(atlas_bounds.xy + (index + 0.5) * texel, atlas_bounds.xy + texel * 0.5, atlas_bounds.zw - texel * 0.5);
	vec4 pixel = texture(atlas, safe_uv);
	vec4 surface = texture(surface_atlas, safe_uv);
	object_surface = surface.a;
	if (object_surface > 0.5) { NORMAL = normalize((VIEW_MATRIX * vec4(surface.rgb * 2.0 - 1.0, 0.0)).xyz); }
	if (pixel.a < 0.001) { discard; }
	ALBEDO = preserve_atlas_palette(pixel.rgb);
	object_pigment = pixel.rgb;
	world_ambient_base = world_native_linear(pixel.rgb) * WORLD_SKY_FILL;
	if (environment_debug == 0) {
		ALBEDO = vec3(1.0);
		EMISSION = foliage_lighting ? world_ambient_emission() : world_emission_input(world_native_linear(pixel.rgb));
	}
	ALPHA = pixel.a;
	ROUGHNESS = 1.0;
	if (environment_debug > 0) { ALBEDO = vec3(1.0); }
}

void light() {
	if (!foliage_lighting && environment_debug == 0) { DIFFUSE_LIGHT = vec3(0.0); } else {
	// Preserve filtered shadow coverage instead of toggling a full crown shade
	// when a moving proxy crosses the old binary attenuation threshold.
	float lit = foliage_lighting ? pixel_shadow_light(ATTENUATION) : 1.0;
	DIFFUSE_LIGHT = mix(vec3(0.48, 0.58, 0.62), vec3(1.0), lit);
	if (foliage_lighting && object_surface > 0.5 && environment_debug == 0) { DIFFUSE_LIGHT = object_diffuse(NORMAL, LIGHT, lit); }
	if (environment_debug == 0) { DIFFUSE_LIGHT = world_direct_light(world_native_linear(object_pigment) * DIFFUSE_LIGHT, LIGHT_COLOR, 1.0); }
	if (environment_debug == 1) { DIFFUSE_LIGHT = vec3(1.0 - step(0.55, lit)); }
	if (environment_debug == 2) { DIFFUSE_LIGHT = vec3(pixel_height / 16.0, 0.0, 1.0); }
	}
}
