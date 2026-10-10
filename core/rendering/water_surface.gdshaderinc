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
uniform sampler2D water_pattern : filter_nearest, repeat_enable;
uniform sampler2D water_sand : source_color, filter_nearest, repeat_enable;

#include "res://core/rendering/water_waves.gdshaderinc"

vec2 water_field_uv(vec2 local_point) {
	return ((floor(local_point) + vec2(0.5)) / 8.0 + vec2(1.0)) / 34.0;
}

float water_clock() {
	return environmental_animation ? mod(animation_time < 0.0 ? TIME : animation_time, 240.0) : 0.0;
}

float water_steps(float value, float levels) {
	return floor(clamp(value, 0.0, 1.0) * levels + 0.001) / levels;
}

vec3 water_palette(float level, float pond) {
	float band = clamp(floor(level * 4.0) * 0.25, 0.0, 6.0);
	vec3 sea = vec3(0.15, 0.29, 0.39);
	vec3 pool = vec3(0.20, 0.29, 0.27);
	sea = mix(sea, vec3(0.17, 0.34, 0.43), clamp(band, 0.0, 1.0));
	pool = mix(pool, vec3(0.23, 0.32, 0.29), clamp(band, 0.0, 1.0));
	sea = mix(sea, vec3(0.19, 0.40, 0.47), clamp(band - 1.0, 0.0, 1.0));
	pool = mix(pool, vec3(0.27, 0.36, 0.32), clamp(band - 1.0, 0.0, 1.0));
	sea = mix(sea, vec3(0.23, 0.47, 0.51), clamp(band - 2.0, 0.0, 1.0));
	pool = mix(pool, vec3(0.30, 0.40, 0.35), clamp(band - 2.0, 0.0, 1.0));
	sea = mix(sea, vec3(0.29, 0.54, 0.54), clamp(band - 3.0, 0.0, 1.0));
	pool = mix(pool, vec3(0.33, 0.44, 0.38), clamp(band - 3.0, 0.0, 1.0));
	sea = mix(sea, vec3(0.36, 0.60, 0.57), clamp(band - 4.0, 0.0, 1.0));
	pool = mix(pool, vec3(0.37, 0.48, 0.41), clamp(band - 4.0, 0.0, 1.0));
	sea = mix(sea, vec3(0.45, 0.65, 0.58), clamp(band - 5.0, 0.0, 1.0));
	pool = mix(pool, vec3(0.42, 0.52, 0.43), clamp(band - 5.0, 0.0, 1.0));
	return mix(sea, pool, pond);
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
	float bottom_patch = texture(water_noise, point / 1024.0 + seed).g;
	float sediment = (1.0 - smoothstep(14.0, mix(32.0, 48.0, bottom_patch), depth))
		* (1.0 - smoothstep(1.2, 3.8, seabed_slope)) * (1.0 - pond);
	if (water_bed_debug) { return vec3(depth / 128.0, sediment, seabed_slope / 4.0); }
	// All beach pixels share one sand material and a gentle bank profile.
	if (coverage < 0.5) {
		if (low < 0.5) { return sand_bottom; }
		return mix(dry, dry * wet_tint, water_steps(motion.wet, 4.0));
	}
	float sheet_depth = 0.08 + min(0.70, max(0.0, motion.edge) * 0.035);
	float sheet = (1.0 - smoothstep(0.0, 4.0, max(0.0, shore)))
		* (1.0 - smoothstep(4.0, 12.0, depth)) * (1.0 - pond);
	depth = mix(depth, sheet_depth, sheet);

	// Seven related colour anchors, quiet native-pixel mottles, and a small set of
	// drawn ripple marks replace the glossy caustic mesh and full-screen facets.
	float band = 6.3 - log2(1.0 + depth) * mix(0.90, 1.15, pond);
	band += (water_steps(broad.g, 3.0) - 0.5) * 0.65;
	vec3 body = water_palette(band, pond);
	vec4 bottom = texture(water_pattern, grain);
	vec3 substrate = mix(vec3(0.30, 0.40, 0.36), vec3(0.34, 0.43, 0.38), step(0.5, bottom_patch));
	vec3 stone = mix(vec3(0.29, 0.43, 0.44), vec3(0.38, 0.49, 0.44), step(0.5, bottom.r));
	substrate = mix(substrate, stone, step(0.20, bottom.r) * mix(0.40, 0.90, pond));
	substrate = mix(substrate, sand_bottom, water_steps(sediment, 4.0));
	substrate = mix(substrate, dry * wet_tint, low * (1.0 - step(0.0, shore)));
	float visible_bottom = water_steps(exp2(-depth * mix(0.24, 0.17, pond)), 4.0);
	vec3 color = mix(body, substrate, visible_bottom * mix(0.88, 0.72, pond));

	vec2 drift = floor(vec2(t, -t) * (256.0 / 240.0) * mix(4.0, 1.0, pond));
	vec4 ripple = texture(water_pattern, (floor(point) + vec2(0.5) + drift + floor(seed * 256.0) * vec2(37.0, 71.0)) / 256.0);
	float shimmer = sin(TAU * (t / 8.0 + ripple.b));
	float stroke = step(0.5, ripple.g) * step(0.25, shimmer);
	float face = step(0.40, motion.height) * motion.energy;
	float ripple_amount = stroke * mix(face * 0.75, 0.20, pond);
	vec3 ripple_color = mix(water_palette(band + 1.0, pond), vec3(0.52, 0.70, 0.66), (1.0 - pond) * 0.45);
	color = mix(color, ripple_color, ripple_amount);
	float spark = stroke * step(0.98, ripple.b) * step(0.70, shimmer);
	color = mix(color, vec3(0.73, 0.81, 0.73), spark * mix(0.45, 0.25, pond));
	color = mix(color, water_palette(band - 1.0, pond), step(0.48, -motion.height) * (1.0 - pond) * 0.12);
	color *= 1.0 - water_steps(motion.hollow, 3.0) * 0.10;
	color = mix(color, vec3(0.48, 0.65, 0.61), water_steps(motion.face, 3.0) * 0.30);
	float foam = step(0.045, motion.foam);
	color = mix(color, vec3(0.57, 0.72, 0.65), foam * 0.40);
	color = mix(color, vec3(0.79, 0.85, 0.74), step(0.36, motion.foam) * 0.78);
	// Quantize final colour as well as shapes; no antialiasing, specular sheet,
	// per-fragment caustic warp or smooth tonal haze survives the art pass.
	color = floor(color * 48.0 + 0.5) / 48.0;
	distortion = motion.distortion;
	reflection_amount = mix(0.24, 0.36, pond) * (1.0 - motion.foam * 0.8);
	return color;
}
