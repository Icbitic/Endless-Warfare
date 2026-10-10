// Layered pixel water. Jess::codes' two authored caustic masks are credited in
// asset/water/LICENSE-Jess-Hammer.txt. The water character, waves and reflected
// scene are our own; they share native world pixels and a continuous GPU clock.
uniform bool water_effects = true;
uniform bool water_reflections = true;
uniform bool water_coverage_debug = false;
uniform bool water_wave_debug = false;
uniform bool water_coast_debug = false;
uniform bool water_energy_debug = false;
uniform float water_seed = 0.0;
uniform sampler2D water_field : filter_linear, repeat_disable;
uniform sampler2D water_coast : filter_linear, repeat_disable;
uniform sampler2D water_noise : filter_linear, repeat_enable;
uniform sampler2D water_caustics : filter_nearest, repeat_enable;
uniform sampler2D water_caustic_highlights : filter_nearest, repeat_enable;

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

vec3 water_surface(vec2 point, vec2 field_uv, vec3 bed, float beach, out vec2 distortion, out float reflection_amount) {
	vec4 field = texture(water_field, field_uv);
	vec4 coast = texture(water_coast, field_uv);
	float pond = step(0.5, field.b);
	float shore = (field.g - 0.5) * 224.0;
	float t = water_clock();
	float depth = field.r * field.r * 128.0;
	vec2 seed = vec2(mod(water_seed, 251.0), mod(floor(water_seed / 251.0), 241.0)) / 256.0;
	vec2 broad = texture(water_noise, point / 512.0 + seed).rg;
	WaterMotion motion = water_motion(point, shore, depth, field.a, pond, t, broad, coast, seed);
	float coverage = mix(1.0, step(0.0, motion.edge), beach);
	distortion = vec2(0.0);
	reflection_amount = 0.0;
	if (water_coverage_debug) { return vec3(coverage, motion.wet * beach, beach); }
	if (water_wave_debug) { return vec3(water_steps(motion.foam, 3.0), water_steps(motion.face, 3.0), coverage); }
	if (water_coast_debug) { return vec3(coast.b, coast.a, pond); }
	if (water_energy_debug) { return vec3(motion.energy, motion.height * 0.5 + 0.5, coast.b); }
	vec3 damp = mix(bed * 0.82, vec3(0.38, 0.53, 0.46), 0.08);
	if (coverage < 0.5) { return mix(bed, damp, motion.wet); }
	depth = mix(depth, 0.2 + max(0.0, motion.edge) * 0.18, beach);

	// Water character varies over whole coves and shelves. Depth and the nearest
	// sandy bank give the colour a geographical cause; the broad clarity field
	// changes absorption gently, never assigning random colours to individual tiles.
	float region = texture(water_noise, point / 4096.0 + seed).r;
	float clarity = mix(0.10, 0.18, region);
	float transmission = water_steps(exp2(-depth * mix(clarity, 0.60, pond)), 16.0);
	float shelf = water_steps(exp2(-depth / 48.0), 16.0);
	float sand = max(coast.a, beach);
	vec3 shallow = mix(vec3(0.32, 0.63, 0.61), vec3(0.48, 0.72, 0.60), sand);
	shallow = mix(shallow, vec3(0.35, 0.57, 0.43), pond);
	vec3 body = mix(vec3(0.19, 0.45, 0.56), vec3(0.22, 0.43, 0.36), pond);
	vec3 deep = mix(vec3(0.13, 0.29, 0.43), vec3(0.19, 0.36, 0.32), pond);
	vec3 color = mix(deep, body, shelf);
	color = mix(color, shallow, transmission * 0.92);
	color *= mix(vec3(0.94, 0.99, 1.05), vec3(1.06, 1.03, 0.95), water_steps(region, 6.0));
	float bottom_patch = water_steps(texture(water_noise, point / 1024.0 + seed).g, 4.0);
	vec3 bottom_color = mix(vec3(0.29, 0.48, 0.43), vec3(0.68, 0.71, 0.49), sand * (0.65 + bottom_patch * 0.35));
	color = mix(color, bottom_color, transmission * mix(0.13, 0.08, pond) * (0.55 + bottom_patch * 0.45));
	color = mix(color, bed, beach * mix(0.30, 0.48, 1.0 - step(2.0, motion.edge)));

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
	color = mix(color, vec3(0.57, 0.78, 0.70), motion.face * 0.38);
	color = mix(color, vec3(0.84, 0.88, 0.74), water_steps(motion.foam, 3.0) * 0.80);
	color *= 1.0 - (1.0 - step(2.0, max(0.0, shore))) * pond * 0.07;
	distortion = motion.distortion;
	reflection_amount = mix(mix(0.62, 0.40, motion.energy), 0.70, pond) * (1.0 - motion.foam * 0.8);
	return color;
}
