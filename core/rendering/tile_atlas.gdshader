shader_type canvas_item;

#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/mud_surface.gdshaderinc"
#include "res://core/rendering/water_surface.gdshaderinc"
uniform bool foliage_lighting = true;
uniform sampler2D terrain_surface_mask : filter_nearest, repeat_disable;
uniform vec4 water_color = vec4(0.3254902, 0.4705882, 0.4352941, 1.0);

varying flat vec4 atlas_bounds;
varying flat vec4 motion;
varying vec4 tint;
varying vec2 local_point;

void vertex() {
	atlas_bounds = CUSTOM0;
	motion = CUSTOM1;
	tint = COLOR;
	local_point = VERTEX;
}

float wind_frame(float clock, vec2 origin, float kind) {
	// Shared world-space phases form moving wind patches, including at seams.
	float phase = dot(floor(origin / 32.0), vec2(0.73, 0.41)) + dot(origin, vec2(0.018, 0.01));
	float tick = floor(mod(clock * (kind > 4.5 ? 4.0 : 3.0) + phase, 16.0));
	// Hold at rest and ease through tip/crown/recovery drawings; never interpolate
	// between sprite pixels or move the simulation cell / its trunk or roots.
	if (tick < 3.0) { return 0.0; }
	if (tick < 5.0) { return 1.0; }
	if (tick < 6.0) { return 2.0; }
	if (tick < 8.0) { return 3.0; }
	if (tick < 11.0) { return 4.0; }
	if (tick < 13.0) { return 5.0; }
	if (tick < 14.0) { return 6.0; }
	return 7.0;
}

bool is_water(vec4 color) {
	return distance(color.rgb, water_color.rgb) < 0.001 && color.a > 0.99;
}

void fragment() {
	// Interpolation at fractional zoom can stray across an atlas region edge.
	// Clamp sampling, keeping the original UV scale and the complete edge pixels.
	vec2 inset = TEXTURE_PIXEL_SIZE * 0.5;
	vec2 safe_uv = clamp(UV, atlas_bounds.xy + inset, atlas_bounds.zw - inset);
	if (motion.z > 0.0) {
		// Padded sprite strips overlap neighboring cells. Resolve texel ties in
		// the same direction for every quad, so fractional zoom cannot sample
		// both transparent margins and open a one-pixel gap between crop rows.
		vec2 texel = floor((UV - atlas_bounds.xy) / TEXTURE_PIXEL_SIZE + vec2(0.001));
		safe_uv = clamp(atlas_bounds.xy + (texel + 0.5) * TEXTURE_PIXEL_SIZE,
			atlas_bounds.xy + inset, atlas_bounds.zw - inset);
	}
	float clock = animation_time >= 0.0 ? animation_time : TIME;
	vec2 frame_offset = vec2(0.0);
	if (environmental_animation && motion.z > 0.0) {
		frame_offset.y = wind_frame(clock, motion.xy, motion.w) * motion.z;
		if (foliage_lighting && motion.w > 3.5) {
			vec2 size = (atlas_bounds.zw - atlas_bounds.xy) / TEXTURE_PIXEL_SIZE;
			float wind = foliage_wind(motion.xy + vec2(size.x * 0.5, size.y - 1.0), 0.0).x;
			float frame = abs(wind) < 0.12 ? 0.0 : (wind < 0.0 ? (abs(wind) > 0.3 ? 2.0 : 1.0) : (wind > 0.3 ? 6.0 : 5.0));
			frame_offset.y = frame * motion.z;
		}
		safe_uv += frame_offset;
	}
	vec4 pixel = texture(TEXTURE, safe_uv);
	vec2 world_pixel = motion.xy + floor((UV - atlas_bounds.xy) / TEXTURE_PIXEL_SIZE + vec2(0.001));
	vec4 surface = texture(terrain_surface_mask, safe_uv);
	vec2 field_uv = water_field_uv(local_point);
	float shore = water_effects && motion.w < 3.5 ? (texture(water_field, field_uv).g - 0.5) * 224.0 : -112.0;
	if (mud_detail_enabled && motion.w < 3.5 && surface.g > 0.5 && shore < -4.0) {
		vec3 normal;
		mud_surface(world_pixel, pixel.rgb, pixel.rgb, normal);
		if (foliage_lighting && length(normal.xz) > 0.001) {
			pixel.rgb *= mud_relief_light(normal, normalize(vec3(mud_sun_slope.x, 1.0, mud_sun_slope.y * 1.2207745888)));
		}
	}
	float sand = surface.b;
	bool beach = motion.w < 3.5 && sand > 0.25;
	bool sea = motion.w > 0.5 && motion.w < 2.5 && is_water(pixel);
	if (water_effects && motion.w < 3.5 && !beach && !sea) {
		if (shore > -8.0 && shore < 8.0 && (surface.a > 0.5 || max(surface.r, surface.g) > 0.5)) {
			vec3 ground = surface.a > 0.5 ? (surface.g > 0.1 ? bank_mud_color : bank_grass_color) : pixel.rgb;
			water_bank(world_pixel, field_uv, ground, pixel.rgb, sea);
		}
	}
	if (water_effects && (sea || beach)) {
		vec2 distortion;
		float reflection_amount;
		pixel.rgb = water_surface(world_pixel, field_uv, float(beach), distortion, reflection_amount);
	}
	COLOR = pixel * tint;
}
