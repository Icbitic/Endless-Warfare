// Pixel coast and water presentation. Native tile silhouettes remain the source
// of bank geometry; physics supplies timing, depth and wash, never blurred rims.
uniform bool water_effects = true;
uniform bool water_reflections = true;
uniform bool water_coverage_debug = false;
uniform bool water_wave_debug = false;
uniform bool water_coast_debug = false;
uniform bool water_energy_debug = false;
uniform bool water_dynamics_debug = false;
uniform bool water_bed_debug = false;
uniform float water_seed = 0.0;
uniform sampler2D water_field : filter_linear, repeat_disable;
uniform sampler2D water_coast : filter_linear, repeat_disable;
uniform sampler2D water_noise : filter_linear, repeat_enable;
uniform sampler2D water_sand : source_color, filter_nearest, repeat_enable;

#include "res://core/rendering/water_waves.gdshaderinc"
#include "res://core/rendering/water_seabed.gdshaderinc"
#include "res://core/rendering/water_tide.gdshaderinc"
#include "res://core/rendering/water_patterns.gdshaderinc"

vec2 water_field_uv(vec2 local_point) {
	return ((floor(local_point) + vec2(0.5)) / 8.0 + vec2(1.0)) / 34.0;
}

float water_clock() {
	return environmental_animation ? mod(animation_time < 0.0 ? TIME : animation_time, 240.0) : 0.0;
}

float water_steps(float value, float levels) {
	return floor(clamp(value, 0.0, 1.0) * levels + 0.001) / levels;
}

vec3 water_surface(vec2 point, vec2 field_uv, vec3 ground, float receiver, float sand,
		out vec2 distortion, out float reflection_amount) {
	vec4 field = texture(water_field, field_uv);
	vec4 coast = texture(water_coast, field_uv);
	float pond = step(0.5, field.b);
	float shore = (field.g - 0.5) * 224.0;
	float t = water_clock();
	float depth = field.r * field.r * 128.0;
	vec2 seed = vec2(mod(water_seed, 251.0), mod(floor(water_seed / 251.0), 241.0)) / 256.0;
	vec2 broad = texture(water_noise, point / 512.0 + seed).rg;
	float seabed_slope = field.a * 4.0;
	// Shore shape and inundation are independent. Bare bank rims receive a
	// small lap; beach swash travels farther. Meadow pixels have no receiver.
	float rim = step(0.5, receiver) * (1.0 - step(2.5, receiver));
	float runup_limit = mix(28.0, 1.5, rim);
	WaterMotion motion = water_motion(point, shore, depth, seabed_slope, pond, t, broad, coast, seed, runup_limit);
	float low = step(0.5, receiver);
	float sandy_water = step(0.08, coast.a) * (1.0 - pond) * (1.0 - step(4.0, depth));
	float bank = max(low, sandy_water);
	float coverage = mix(1.0, step(0.0, motion.edge), bank);
	float beach_wash = max(sand, step(2.5, receiver)) * (1.0 - pond);
	beach_wash = max(beach_wash, sandy_water);
	float tide_edge = 8.0;
	if (beach_wash > 0.5 && shore < 12.0 && shore > -40.0) {
		tide_edge = water_tide_edge(point, field_uv, seed, t);
		// A sub-pixel seaward retreat can uncover one pixel of the same rounded
		// mask. Inland movement is the tile-based flood, never a warped contour.
		tide_edge += min(0.0, motion.edge - shore);
		coverage = step(0.0, tide_edge);
	}
	distortion = vec2(0.0);
	reflection_amount = 0.0;
	if (water_coverage_debug) { return vec3(coverage, step(0.2, motion.wet) * bank, bank); }
	if (water_wave_debug) { return vec3(water_steps(motion.foam, 3.0), water_steps(motion.face, 3.0), coverage); }
	if (water_coast_debug) { return vec3(coast.b, coast.a, pond); }
	if (water_energy_debug) { return vec3(motion.energy, motion.height * 0.5 + 0.5, coast.b); }
	if (water_dynamics_debug) { return vec3(motion.runup / 32.0, motion.flow / 128.0 + 0.5, motion.breaking); }

	vec2 grain = (floor(point) + vec2(0.5) + floor(seed * 256.0) * vec2(37.0, 71.0)) / 256.0;
	vec3 dry_sand = texture(water_sand, grain).rgb;
	vec3 sand_bottom = dry_sand * vec3(0.766, 0.806, 0.863);
	float sand_material = max(sand, step(2.5, receiver));
	vec3 dry = mix(ground, dry_sand, sand_material);
	vec3 wet_tint = receiver > 1.5 && receiver < 2.5 ? vec3(0.69, 0.74, 0.77) : vec3(0.80, 0.85, 0.79);
	wet_tint = mix(wet_tint, vec3(0.766, 0.806, 0.863), sand_material);
	vec4 bed_tile = water_bed_tile(point, field_uv);
	float bed = round(bed_tile.r * 2.0);
	if (water_bed_debug) { return vec3(1.0 - step(0.5, bed), step(0.5, bed) * (1.0 - step(1.5, bed)), step(1.5, bed)); }
	// All beach pixels share one sand material and a gentle bank profile.
	if (coverage < 0.5) {
		if (low < 0.5) { return sand_bottom; }
		return mix(dry, dry * wet_tint, water_steps(motion.wet, 4.0));
	}
	float sheet_depth = 0.08 + min(0.70, max(0.0, motion.edge) * 0.035);
	float sheet = (1.0 - smoothstep(0.0, 4.0, max(0.0, shore)))
		* (1.0 - smoothstep(4.0, 12.0, depth)) * (1.0 - pond);
	// Paint optical thickness by rounded material tile, not by smooth depth
	// contours. The continuous field above remains the input to wave physics.
	// Only the four-pixel beach-sheet join thins the water over an exposed bank.
	float bank_receiver = low * (1.0 - step(0.0, shore));
	vec3 color = water_bed_paint(bed, dry_sand, pond, sheet, sheet_depth, dry * wet_tint, bank_receiver);
	if (bed_tile.a > 0.0) {
		// These are two authored palette steps in a rounded transition tile,
		// not antialiasing or a smooth depth gradient.
		vec3 neighbour = water_bed_paint(round(bed_tile.b * 2.0), dry_sand, pond, sheet, sheet_depth, dry * wet_tint, bank_receiver);
		color = mix(color, neighbour, bed_tile.a);
	}
	color = water_pattern_color(color, point, seed, t, pond, motion, shore, beach_wash, tide_edge);
	distortion = motion.distortion;
	reflection_amount = mix(0.24, 0.36, pond) * (1.0 - motion.foam * 0.8);
	return color;
}
