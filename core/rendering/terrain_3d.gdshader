shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled, depth_prepass_alpha;

#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/pixel_palette.gdshaderinc"
#include "res://core/rendering/meadow.gdshaderinc"
#include "res://core/rendering/mud_surface.gdshaderinc"
#include "res://core/rendering/water_surface.gdshaderinc"
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
uniform sampler2D terrain_surface_mask : filter_nearest, repeat_disable;
uniform sampler2D water_reflection_texture : source_color, filter_nearest, repeat_disable;
uniform vec2 water_reflection_scale = vec2(1.0);
uniform vec2 water_view_size = vec2(1.0);
uniform vec4 water_color = vec4(0.3254902, 0.4705882, 0.4352941, 1.0);
uniform bool foliage_lighting = true;
uniform int environment_debug = 0;
uniform bool meadow_enabled = true;
varying flat vec4 atlas_bounds;
varying flat vec4 motion;
varying vec2 world_point;
varying vec2 local_point;
varying float mud_relief;

void vertex() {
	atlas_bounds = CUSTOM0;
	motion = CUSTOM1;
	vec3 point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_point = presentation_point(vec2(point.x, point.z / 1.2207745888));
	local_point = vec2(VERTEX.x, VERTEX.z / 1.2207745888);
}

void fragment() {
	vec2 texel_size = 1.0 / vec2(textureSize(atlas, 0));
	vec2 safe_uv = clamp(UV, atlas_bounds.xy + texel_size * 0.5, atlas_bounds.zw - texel_size * 0.5);
	vec4 pixel = texture(atlas, safe_uv);
	vec4 surface = texture(terrain_surface_mask, safe_uv);
	vec2 field_uv = water_field_uv(local_point);
	float shore = water_effects && motion.w < 3.5 ? (texture(water_field, field_uv).g - 0.5) * 224.0 : -112.0;
	mud_relief = 0.0;
	if (mud_detail_enabled && motion.w < 3.5 && surface.g > 0.5 && shore < -4.0) {
		vec2 point = motion.xy + floor((UV - atlas_bounds.xy) / texel_size + vec2(0.001));
		vec3 normal;
		mud_surface(point, pixel.rgb, pixel.rgb, normal);
		mud_relief = float(length(normal.xz) > 0.001);
		NORMAL = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
	}
	if (meadow_enabled && motion.w < 3.5 && surface.r > 0.5) {
		// Replace the old grass speckles only while the meadow is active. The
		// compiled mask protects shoreline, mud, rocks and every overlay texel.
		pixel.rgb = meadow_color(world_point);
	}
	bool beach = motion.w < 3.5 && surface.b > 0.25;
	bool sea = motion.w > 0.5 && motion.w < 2.5 && distance(pixel.rgb, water_color.rgb) < 0.002;
	if (water_effects && motion.w < 3.5 && !beach && !sea) {
		if (shore > -8.0 && shore < 8.0 && (surface.a > 0.5 || max(surface.r, surface.g) > 0.5)) {
			vec2 point = motion.xy + floor((UV - atlas_bounds.xy) / texel_size + vec2(0.001));
			vec3 ground = pixel.rgb;
			if (surface.a > 0.5) { ground = surface.g > 0.1 ? bank_mud_color : (meadow_enabled ? meadow_color(world_point) : bank_grass_color); }
			water_bank(point, field_uv, ground, pixel.rgb, sea);
		}
	}
	if (water_effects && (sea || beach)) {
		vec2 point = motion.xy + floor((UV - atlas_bounds.xy) / texel_size + vec2(0.001));
		vec2 distortion;
		float reflection_amount;
		pixel.rgb = water_surface(point, field_uv, float(beach), distortion, reflection_amount);
		if (water_reflections && environment_debug == 0 && reflection_amount > 0.0) {
			// A mirrored camera sees the same world, including objects beyond the
			// main screen. Flip its vertical projection back onto the water plane.
			vec2 reflection_uv = (vec2(SCREEN_UV.x, 1.0 - SCREEN_UV.y) - 0.5) * water_reflection_scale + 0.5;
			reflection_uv += distortion / water_view_size * water_reflection_scale;
			vec4 reflection = texture(water_reflection_texture, reflection_uv);
			float inside = float(all(greaterThanEqual(reflection_uv, vec2(0.0))) && all(lessThanEqual(reflection_uv, vec2(1.0))));
			vec3 reflected_color = mix(reflection.rgb, pixel.rgb, 0.12);
			pixel.rgb = mix(pixel.rgb, reflected_color, reflection.a * reflection_amount * inside);
		}
	}
	if (pixel.a < 0.001) { discard; }
	ALBEDO = preserve_atlas_palette(pixel.rgb);
	ALPHA = pixel.a;
	if (environment_debug == 1) { ALBEDO = vec3(1.0); }
	ROUGHNESS = 1.0;
}

void light() {
	float lit = foliage_lighting ? step(0.55, ATTENUATION) : 1.0;
	DIFFUSE_LIGHT = mix(vec3(0.48, 0.58, 0.62), vec3(1.0), lit);
	if (foliage_lighting && mud_relief > 0.5 && environment_debug == 0) {
		DIFFUSE_LIGHT *= mud_relief_light(NORMAL, LIGHT);
	}
	if (environment_debug == 1) { DIFFUSE_LIGHT = vec3(1.0 - lit); }
}
