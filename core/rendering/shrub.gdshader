shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled;

#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/pixel_palette.gdshaderinc"
#include "res://core/rendering/terrain_patterns.gdshaderinc"
#include "res://core/rendering/object_light.gdshaderinc"
uniform sampler2D shrub_atlas : filter_nearest, repeat_disable;
uniform sampler2D surface_atlas : filter_nearest, repeat_disable;
uniform bool foliage_lighting = true;
uniform int environment_debug = 0;
varying flat float shape;
varying vec3 crown_light_point;
varying flat float mirrored;
varying float object_surface;
varying vec3 object_pigment;

void vertex() {
	shape = INSTANCE_CUSTOM.w;
	mirrored = float(INSTANCE_CUSTOM.z > 0.5);
	if (mirrored > 0.5) { UV.x = 1.0 - UV.x; }
	crown_light_point = (MODELVIEW_MATRIX * vec4(0.0, VERTEX.y, 0.0, 1.0)).xyz;
}

vec4 shrub_pixel(vec2 uv) {
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThanEqual(uv, vec2(1.0)))) { return vec4(0.0); }
	ivec2 size = textureSize(shrub_atlas, 0);
	ivec2 pixel = ivec2(floor(uv * float(size.y)));
	vec4 drawing = texelFetch(shrub_atlas, pixel + ivec2(int(shape) * size.y, 0), 0);
	drawing.rgb = palette_source(drawing.rgb);
	return drawing;
}

void fragment() {
	world_reflected = vec4(0.0);
	vec4 drawing = shrub_pixel(UV);
	if (drawing.a < 0.5) { discard; }
	LIGHT_VERTEX = shadow_probe(crown_light_point, VIEW_MATRIX, INV_VIEW_MATRIX);
	ivec2 size = textureSize(surface_atlas, 0);
	ivec2 pixel = ivec2(floor(UV * float(size.y))) + ivec2(int(shape) * size.y, 0);
	vec4 surface = texelFetch(surface_atlas, pixel, 0);
	object_surface = surface.a;
	vec3 normal = surface.rgb * 2.0 - 1.0;
	normal.x *= mirrored > 0.5 ? -1.0 : 1.0;
	NORMAL = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
	// Native outlines and flower pigments remain; direction comes from geometry.
	ALBEDO = preserve_atlas_palette(drawing.rgb);
	object_pigment = drawing.rgb;
	world_ambient_base = world_native_linear(drawing.rgb) * WORLD_SKY_FILL;
	if (environment_debug == 0) {
		ALBEDO = vec3(1.0);
		EMISSION = foliage_lighting ? world_ambient_emission() : world_emission_input(world_native_linear(drawing.rgb));
	}
	ROUGHNESS = 1.0;
	if (environment_debug > 0) { ALBEDO = vec3(1.0); }
}

void light() {
	if (!foliage_lighting && environment_debug == 0) { DIFFUSE_LIGHT = vec3(0.0); } else {
	float lit = foliage_lighting ? pixel_shadow_light(ATTENUATION) : 1.0;
	DIFFUSE_LIGHT = mix(vec3(0.48, 0.58, 0.62), vec3(1.0), lit);
	if (foliage_lighting && environment_debug == 0) { DIFFUSE_LIGHT = object_diffuse(NORMAL, LIGHT, lit); }
	if (environment_debug == 0) { DIFFUSE_LIGHT = world_direct_light(world_native_linear(object_pigment) * DIFFUSE_LIGHT, LIGHT_COLOR, 1.0); }
	if (environment_debug == 1) { DIFFUSE_LIGHT = vec3(1.0 - step(0.55, lit)); }
	}
}
