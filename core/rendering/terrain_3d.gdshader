shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled, depth_prepass_alpha;

#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/pixel_palette.gdshaderinc"
#include "res://core/rendering/meadow.gdshaderinc"
#include "res://core/rendering/mud_surface.gdshaderinc"
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
uniform sampler2D terrain_surface_mask : filter_nearest, repeat_disable;
uniform sampler2D water_frames : source_color, filter_nearest, repeat_disable;
uniform vec4 water_color = vec4(0.3254902, 0.4705882, 0.4352941, 1.0);
uniform bool foliage_lighting = true;
uniform int environment_debug = 0;
uniform bool meadow_enabled = true;
varying flat vec4 atlas_bounds;
varying flat vec4 motion;
varying vec2 world_point;
varying float mud_relief;

void vertex() {
	atlas_bounds = CUSTOM0;
	motion = CUSTOM1;
	vec3 point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_point = presentation_point(vec2(point.x, point.z / 1.2207745888));
}

void fragment() {
	vec2 texel_size = 1.0 / vec2(textureSize(atlas, 0));
	vec2 safe_uv = clamp(UV, atlas_bounds.xy + texel_size * 0.5, atlas_bounds.zw - texel_size * 0.5);
	vec4 pixel = texture(atlas, safe_uv);
	vec2 surface = texture(terrain_surface_mask, safe_uv).rg;
	mud_relief = 0.0;
	if (mud_detail_enabled && motion.w < 3.5 && surface.g > 0.5) {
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
	if (environmental_animation && motion.w > 0.5 && motion.w < 2.5 && distance(pixel.rgb, water_color.rgb) < 0.002) {
		vec2 point = motion.xy + floor((UV - atlas_bounds.xy) / texel_size + vec2(0.001));
		float phase = mod(dot(floor(point / 64.0), vec2(3.0, 5.0)), 8.0);
		float frame = floor(mod(foliage_clock() * 4.0 + phase, 8.0));
		vec2 uv = (vec2(mod(frame, 4.0), floor(frame / 4.0)) * 64.0 + mod(point, 64.0) + 0.5) / vec2(256.0, 128.0);
		vec4 ripple = texture(water_frames, uv);
		pixel.rgb = mix(pixel.rgb, ripple.rgb, ripple.a * 0.62);
		if (motion.w > 1.5) {
			// Retain the existing one-pixel wet-edge shimmer on water texels.
			vec2 lo = atlas_bounds.xy + texel_size * 0.5;
			vec2 hi = atlas_bounds.zw - texel_size * 0.5;
			float edge = float(distance(texture(atlas, clamp(safe_uv + vec2(texel_size.x, 0.0), lo, hi)).rgb, water_color.rgb) > 0.002)
				+ float(distance(texture(atlas, clamp(safe_uv - vec2(texel_size.x, 0.0), lo, hi)).rgb, water_color.rgb) > 0.002)
				+ float(distance(texture(atlas, clamp(safe_uv + vec2(0.0, texel_size.y), lo, hi)).rgb, water_color.rgb) > 0.002)
				+ float(distance(texture(atlas, clamp(safe_uv - vec2(0.0, texel_size.y), lo, hi)).rgb, water_color.rgb) > 0.002);
			float pulse = floor(mod(foliage_clock() * 2.0 + dot(floor(point / 8.0), vec2(0.7, 0.3)), 4.0));
			float strength = pulse == 1.0 ? 0.16 : (pulse == 2.0 ? 0.08 : 0.0);
			pixel.rgb = mix(pixel.rgb, vec3(0.396, 0.545, 0.494), min(edge, 1.0) * strength);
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
