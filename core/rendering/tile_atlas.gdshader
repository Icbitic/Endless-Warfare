shader_type canvas_item;

#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/mud_surface.gdshaderinc"
uniform bool foliage_lighting = true;
uniform sampler2D terrain_surface_mask : filter_nearest, repeat_disable;
uniform sampler2D water_frames : filter_nearest, repeat_disable;
uniform vec4 water_color = vec4(0.3254902, 0.4705882, 0.4352941, 1.0);
uniform float water_strength : hint_range(0.0, 1.0) = 0.62;

varying flat vec4 atlas_bounds;
varying flat vec4 motion;
varying vec4 tint;

void vertex() {
	atlas_bounds = CUSTOM0;
	motion = CUSTOM1;
	tint = COLOR;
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
	if (mud_detail_enabled && motion.w < 3.5 && texture(terrain_surface_mask, safe_uv).g > 0.5) {
		vec2 point = motion.xy + floor((UV - atlas_bounds.xy) / TEXTURE_PIXEL_SIZE + vec2(0.001));
		vec3 normal;
		mud_surface(point, pixel.rgb, pixel.rgb, normal);
		if (foliage_lighting && length(normal.xz) > 0.001) {
			pixel.rgb *= mud_relief_light(normal, normalize(vec3(mud_sun_slope.x, 1.0, mud_sun_slope.y * 1.2207745888)));
		}
	}
	if (environmental_animation && motion.w > 0.5 && motion.w < 2.5 && is_water(pixel)) {
		// Quantize small local coordinates before adding the world origin. This
		// avoids interpolating large coordinates and resolves clipped texel ties
		// consistently even on the far side of a large world.
		vec2 world_pixel = motion.xy + floor((UV - atlas_bounds.xy) / TEXTURE_PIXEL_SIZE + vec2(0.001));
		vec2 patch = floor(world_pixel / 64.0);
		float phase = mod(dot(patch, vec2(3.0, 5.0)), 8.0);
		float frame = floor(mod(clock * 4.0 + phase, 8.0));
		vec2 local_pixel = mod(world_pixel, 64.0);
		vec2 ripple_uv = (vec2(mod(frame, 4.0), floor(frame / 4.0)) * 64.0 + local_pixel + 0.5) / vec2(256.0, 128.0);
		vec4 ripple = texture(water_frames, ripple_uv);
		pixel.rgb = mix(pixel.rgb, ripple.rgb, ripple.a * water_strength);
		if (motion.w > 1.5) {
			// A one-pixel wet-edge shimmer stays strictly on authored water texels.
			// Banks and the land/water silhouette are never displaced or repainted.
			vec2 lo = atlas_bounds.xy + inset + frame_offset;
			vec2 hi = atlas_bounds.zw - inset + frame_offset;
			float edge = float(!is_water(texture(TEXTURE, clamp(safe_uv + vec2(TEXTURE_PIXEL_SIZE.x, 0.0), lo, hi))))
				+ float(!is_water(texture(TEXTURE, clamp(safe_uv - vec2(TEXTURE_PIXEL_SIZE.x, 0.0), lo, hi))))
				+ float(!is_water(texture(TEXTURE, clamp(safe_uv + vec2(0.0, TEXTURE_PIXEL_SIZE.y), lo, hi))))
				+ float(!is_water(texture(TEXTURE, clamp(safe_uv - vec2(0.0, TEXTURE_PIXEL_SIZE.y), lo, hi))));
			float pulse = floor(mod(clock * 2.0 + dot(floor(world_pixel / 8.0), vec2(0.7, 0.3)), 4.0));
			float strength = pulse == 1.0 ? 0.16 : (pulse == 2.0 ? 0.08 : 0.0);
			pixel.rgb = mix(pixel.rgb, vec3(0.396, 0.545, 0.494), min(edge, 1.0) * strength);
		}
	}
	COLOR = pixel * tint;
}
