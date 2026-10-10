// Layered pixel water. Jess::codes' two authored caustic masks are credited in
// asset/water/LICENSE-Jess-Hammer.txt. The water character, waves and reflected
// scene are our own; they share native world pixels and a continuous GPU clock.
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
uniform sampler2D water_caustics : filter_nearest, repeat_enable;
uniform sampler2D water_caustic_highlights : filter_nearest, repeat_enable;
uniform sampler2D water_sand : source_color, filter_nearest, repeat_enable;
uniform vec3 bank_grass_color = vec3(0.41960784, 0.48235294, 0.22352941);
uniform vec3 bank_mud_color = vec3(0.42352941, 0.30980392, 0.25098039);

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

// Replace the atlas's dark rectangular cliff face with a small soil/root lip
// following the same rounded coast as the water. The mask restricts this to
// natural ground; walls, floors, bridges and objects never enter this path.
void water_bank(vec2 point, vec2 field_uv, vec3 ground, out vec3 color, out bool sea) {
	vec4 field = texture(water_field, field_uv);
	vec4 coast = texture(water_coast, field_uv);
	float shore = (field.g - 0.5) * 224.0;
	vec2 seed = vec2(mod(water_seed, 251.0), mod(floor(water_seed / 251.0), 241.0)) / 256.0;
	float grain = texture(water_noise, point / 128.0 + seed).g;
	float edge = shore + (grain - 0.5) * 1.5;
	sea = edge > 0.0;
	float width = mix(0.65, 2.2, smoothstep(0.15, 2.5, field.a * 4.0));
	width *= 1.0 - smoothstep(0.12, 0.65, coast.a) * 0.65;
	float lip = smoothstep(-width - 0.7, -width + 0.3, edge);
	float facing = floor(clamp(coast.g, 0.0, 0.99) * 3.0) / 2.0;
	vec3 earth = mix(vec3(0.38, 0.34, 0.24), vec3(0.49, 0.43, 0.30), facing);
	earth *= 0.96 + step(0.60, grain) * 0.08;
	color = mix(ground, earth, lip);
}

vec3 water_surface(vec2 point, vec2 field_uv, float beach, out vec2 distortion, out float reflection_amount) {
	vec4 field = texture(water_field, field_uv);
	vec4 coast = texture(water_coast, field_uv);
	float pond = step(0.5, field.b);
	float shore = (field.g - 0.5) * 224.0;
	float t = water_clock();
	float depth = field.r * field.r * 128.0;
	vec2 seed = vec2(mod(water_seed, 251.0), mod(floor(water_seed / 251.0), 241.0)) / 256.0;
	vec2 broad = texture(water_noise, point / 512.0 + seed).rg;
	float seabed_slope = field.a * 4.0;
	WaterMotion motion = water_motion(point, shore, depth, seabed_slope, pond, t, broad, coast, seed);
	// A shallow sandy fringe can also recede beyond the painted waterline.
	// Otherwise a rigid tile silhouette remains visible between every wave.
	// This local receiver only permits sub-pixel backwash beside actual sand.
	// It never supplies the seabed's colour or its depth.
	float sandy_water = step(0.08, coast.a) * (1.0 - pond) * (1.0 - step(4.0, depth));
	float bank = max(beach, sandy_water);
	float coverage = mix(1.0, step(0.0, motion.edge), bank);
	distortion = vec2(0.0);
	reflection_amount = 0.0;
	if (water_coverage_debug) { return vec3(coverage, step(0.2, motion.wet) * bank, bank); }
	if (water_wave_debug) { return vec3(water_steps(motion.foam, 3.0), water_steps(motion.face, 3.0), coverage); }
	if (water_coast_debug) { return vec3(coast.b, coast.a, pond); }
	if (water_energy_debug) { return vec3(motion.energy, motion.height * 0.5 + 0.5, coast.b); }
	if (water_dynamics_debug) { return vec3(motion.runup / 32.0, motion.flow / 128.0 + 0.5, motion.breaking); }
	// One larger, sharply sampled pattern continues from dry beach to seabed.
	// Seed offsets are integral, so fractional presentation phases cannot blur it.
	vec2 grain = (floor(point) + vec2(0.5) + floor(seed * 256.0) * vec2(37.0, 71.0)) / 256.0;
	vec3 dry_sand = texture(water_sand, grain).rgb;
	vec3 damp = dry_sand * vec3(0.766, 0.806, 0.863);
	vec3 sand_bottom = damp;
	// A submerged sediment field follows the same local bathymetry everywhere,
	// including channels between unlike banks and the shelf beyond an island.
	// Broad variation changes sediment gradually; it cannot inherit a different
	// coast from a nearest-source lookup or stop at a shore-distance cutoff.
	float bottom_patch = texture(water_noise, point / 1024.0 + seed).g;
	float sediment = (1.0 - smoothstep(14.0, mix(32.0, 48.0, bottom_patch), depth))
		* (1.0 - smoothstep(1.2, 3.8, seabed_slope)) * (1.0 - pond);
	if (water_bed_debug) { return vec3(depth / 128.0, sediment, seabed_slope / 4.0); }
	if (coverage < 0.5) {
		if (beach < 0.5) {
			return sand_bottom;
		}
		return mix(dry_sand, damp, water_steps(motion.wet, 4.0));
	}
	// Inland coverage is a thin moving sheet. One half-cell at the coastline
	// joins it to the sampled seabed, independent of bank material. Everywhere
	// farther offshore uses the actual depth without a painted sand apron.
	float sheet_depth = 0.08 + min(0.70, max(0.0, motion.edge) * 0.035);
	float sheet = (1.0 - smoothstep(0.0, 4.0, max(0.0, shore)))
		* (1.0 - smoothstep(4.0, 12.0, depth)) * (1.0 - pond);
	depth = mix(depth, sheet_depth, sheet);

	// Water character varies over whole coves and shelves. Depth and sediment
	// give the colour a geographical cause; the broad clarity field
	// changes absorption gently, never assigning random colours to individual tiles.
	float region = texture(water_noise, point / 4096.0 + seed).r;
	float clarity = mix(0.85, 1.15, region);
	// Red light disappears first. The same seabed grain fades into turquoise,
	// then blue, rather than switching from a sand overlay to opaque tile water.
	vec3 absorption = mix(vec3(0.30, 0.14, 0.095), vec3(0.45, 0.28, 0.32), pond);
	vec3 transmission = exp2(-depth * absorption * clarity);
	float shelf = exp2(-depth / 22.0);
	vec3 body = mix(vec3(0.18, 0.59, 0.68), vec3(0.22, 0.48, 0.37), pond);
	vec3 deep = mix(vec3(0.12, 0.30, 0.45), vec3(0.19, 0.36, 0.32), pond);
	vec3 medium = mix(deep, body, shelf);
	vec3 bottom_color = mix(vec3(0.27, 0.43, 0.38), vec3(0.36, 0.48, 0.40), bottom_patch);
	bottom_color = mix(bottom_color, sand_bottom, sediment);
	vec3 color = bottom_color * transmission + medium * (vec3(1.0) - transmission);
	color *= mix(vec3(0.98, 0.99, 1.02), vec3(1.02, 1.01, 0.98), region);

	// Caustics stay attached to the seabed while their edges deform. Independent
	// broad fading reveals and hides cells instead of sliding the whole pattern.
	vec2 flow = texture(water_noise, point / 256.0 + seed + vec2(t, -t) / 120.0).rg * 2.0 - 1.0;
	vec2 caustic_u = mix(vec2(109.0, 13.0), vec2(167.0, 19.0), pond);
	vec2 caustic_v = mix(vec2(-11.0, 113.0), vec2(-17.0, 173.0), pond);
	vec2 caustic_uv = vec2(dot(point, caustic_u), dot(point, caustic_v)) / 65536.0 + seed
		+ flow * mix(0.026, 0.012, pond);
	float caustic = texture(water_caustics, caustic_uv).a;
	float junction = texture(water_caustic_highlights, caustic_uv).a;
	float fade = texture(water_noise, point / 512.0 + seed + vec2(-t, t * 2.0) / 240.0).r;
	fade = water_steps(smoothstep(0.25, 0.72, fade), 3.0);
	float caustic_visibility = fade * mix(0.30, 0.10, pond) * water_steps(exp2(-depth * 0.17), 8.0);
	color = mix(color, vec3(0.65, 0.83, 0.68), caustic * caustic_visibility);
	color = mix(color, vec3(0.82, 0.89, 0.73), junction * caustic_visibility);

	// Five broad face tones carry volume; the bright accents occupy much less
	// area. Reflected sky colour follows wave orientation, including open ocean
	// where there are no trees or structures to reflect.
	float face = water_steps(motion.height * 0.5 + 0.5, 5.0) - 0.5;
	color *= 1.0 + face * mix(0.22, 0.05, pond);
	float sky = texture(water_noise, point / 2048.0 + seed + vec2(t, 0.0) / 240.0).r;
	float sky_light = water_steps(smoothstep(-0.25, 0.85, -motion.slope.y), 4.0) * (0.35 + sky * 0.65);
	color = mix(color, mix(vec3(0.40, 0.61, 0.72), vec3(0.64, 0.75, 0.78), sky), sky_light * mix(0.17, 0.06, pond));
	vec2 specular_uv = point * vec2(509.0, 2053.0) / 65536.0 + seed;
	float a = texture(water_noise, specular_uv + vec2(t, 0.0) / 60.0).b;
	float b = texture(water_noise, point * vec2(541.0, 1027.0) / 65536.0 + seed + vec2(-t, t) / 120.0).a;
	float overlay = mix(2.0 * a * b, 1.0 - 2.0 * (1.0 - a) * (1.0 - b), step(0.5, a));
	float glint = water_steps(smoothstep(0.75, 0.89, overlay), 2.0);
	glint *= mix(smoothstep(0.0, 0.6, motion.height) * motion.energy, 0.18, pond);
	color = mix(color, vec3(0.75, 0.85, 0.74), glint * 0.38);
	color = mix(color, vec3(0.63, 0.79, 0.74), motion.glint * 0.46);
	color *= 1.0 - motion.hollow * 0.22;
	color = mix(color, vec3(0.57, 0.78, 0.70), water_steps(motion.face, 4.0) * 0.65);
	// A weak crest keeps one readable tone instead of disappearing below the
	// first quantization level. Strong heads receive two brighter pixel tones.
	float foam_tone = step(0.045, motion.foam) * (0.35 + water_steps(motion.foam, 3.0) * 0.65);
	color = mix(color, vec3(0.82, 0.90, 0.84), foam_tone * 0.88);
	color *= 1.0 - (1.0 - step(2.0, max(0.0, shore))) * pond * 0.07;
	distortion = motion.distortion;
	reflection_amount = mix(mix(0.62, 0.40, motion.energy), 0.70, pond) * (1.0 - motion.foam * 0.8);
	return color;
}
