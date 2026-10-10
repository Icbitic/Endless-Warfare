// Original implementation inspired by Jess::codes' depth/caustics/foam layering.
// All sampling is on native world pixels; the wave periods also wrap exactly
// at the floating-origin phase boundary. No screen-space procedural noise.
uniform bool water_effects = true;
uniform bool water_reflections = true;
uniform sampler2D water_field : filter_linear, repeat_disable;
uniform sampler2D water_noise : filter_linear, repeat_enable;

vec2 water_field_uv(vec2 local_point) {
	return (local_point / 8.0 + vec2(1.0)) / 34.0;
}

float water_clock() {
	return environmental_animation ? floor(foliage_clock() * 8.0) / 8.0 : 0.0;
}

vec2 water_distortion(vec2 point, float pond, float t) {
	float frequency = mix(1.0, 3.0, pond);
	float a = dot(point, vec2(127.0, 593.0)) * frequency * TAU / 65536.0 - t * TAU / 8.0;
	float b = dot(point, vec2(-71.0, 947.0)) * frequency * TAU / 65536.0 - t * TAU * 3.0 / 16.0;
	return round(vec2(sin(a) + sin(b) * 0.4, cos(b) * 0.55) * mix(2.0, 0.8, pond));
}

vec3 water_surface(vec2 point, vec2 field_uv, vec3 original, out vec2 distortion, out float reflection_amount) {
	vec4 field = texture(water_field, field_uv);
	// Normalize basin identity by water coverage where the texture interpolates
	// across a bank, so a pond's edge never inherits ocean surf from land texels.
	float pond = step(0.5, field.b / max(field.a, 0.001));
	float depth = field.r * field.r * 128.0;
	float shore = max(0.0, (field.g - 0.5) * 224.0 - 3.0);
	float t = water_clock();
	vec2 drift = vec2(sin(t * TAU / 16.0), cos(t * TAU / 16.0)) * 0.045;
	vec2 small = texture(water_noise, point / 128.0 + drift).rg;
	vec2 broad = texture(water_noise, point / 512.0).rg;
	float depth_tone = floor(clamp(log2(1.0 + depth) / 5.2, 0.0, 0.999) * 4.0) / 3.0;
	vec3 shallow = mix(vec3(0.48, 0.63, 0.55), vec3(0.42, 0.57, 0.48), pond);
	vec3 deep = mix(original * vec3(0.70, 0.84, 0.97), vec3(0.27, 0.43, 0.38), pond);
	vec3 color = mix(shallow, deep, depth_tone);
	float bottom = (1.0 - smoothstep(1.5, 9.0, depth)) * (1.0 - smoothstep(32.0, 72.0, shore));
	float bed = floor(broad.g * 3.0) / 2.0;
	color = mix(color, mix(vec3(0.53, 0.60, 0.45), vec3(0.43, 0.53, 0.41), bed), bottom * mix(0.30, 0.20, pond));
	// Narrow, connected caustic contours, with quiet gaps between them.
	float caustic = 1.0 - smoothstep(0.012, 0.026, abs(small.r - 0.50));
	caustic *= step(0.48, broad.r) * bottom;
	color = mix(color, shallow * 1.09, caustic * mix(0.40, 0.23, pond));
	float frequency = mix(1.0, 3.0, pond);
	float a = dot(point, vec2(127.0, 593.0)) * frequency * TAU / 65536.0 - t * TAU / 8.0;
	float b = dot(point, vec2(-71.0, 947.0)) * frequency * TAU / 65536.0 - t * TAU * 3.0 / 16.0;
	float swell = sin(a + (broad.r - 0.5) * 1.8) + sin(b) * 0.35;
	float slope = cos(a) * 0.72 + cos(b) * 0.28;
	float wave_tone = slope > 0.45 ? 1.055 : (slope < -0.50 ? 0.95 : 1.0);
	color *= mix(wave_tone, mix(0.985, 1.025, step(0.50, slope)), pond);
	float crest = step(0.97, swell) * step(0.60, broad.g) * (1.0 - pond);
	color = mix(color, shallow * 1.09, crest * 0.36);
	// A distance phase moves toward shore everywhere, including curved bays.
	// The wave breaks on the existing authored coast rather than moving tiles.
	float arrival = sin(shore * 0.22 + t * TAU / 4.0 + (small.g - 0.5) * 2.0);
	float foam = step(0.88, arrival) * step(0.44, small.r) * (1.0 - smoothstep(16.0, 48.0, shore));
	float lip = (1.0 - smoothstep(0.0, 2.2, shore)) * step(0.45, small.g);
	foam = max(foam, lip * 0.55) * (1.0 - pond);
	color = mix(color, vec3(0.73, 0.81, 0.70), foam * 0.72);
	float bank = (1.0 - smoothstep(0.0, 2.8, shore)) * pond;
	color *= 1.0 - bank * 0.09;
	// Restrained sky sheen; connected short glints rather than white speckles.
	float ripple = sin(dot(point, vec2(911.0, -277.0)) * TAU / 65536.0 + t * TAU / 4.0 + small.g);
	float glint = step(0.985, ripple) * step(0.64, small.r) * (1.0 - foam);
	color = mix(color, vec3(0.69, 0.78, 0.69), glint * mix(0.38, 0.18, pond));
	distortion = water_distortion(point, pond, t);
	float breaks = mix(0.55, 1.0, step(0.37, small.g));
	reflection_amount = mix(0.30, 0.47, pond) * breaks * (1.0 - foam * 0.7);
	return color;
}

vec3 water_swash(vec2 point, vec2 field_uv, vec3 sand) {
	vec4 field = texture(water_field, field_uv);
	float inland = max(0.0, (0.5 - field.g) * 224.0 - 3.0);
	float variation = texture(water_noise, point / 128.0).g;
	float arrival = 0.5 + 0.5 * sin(water_clock() * TAU / 4.0 + variation * 2.0);
	float reach = 1.0 + arrival * 4.0;
	float wash = 1.0 - smoothstep(reach - 1.0, reach + 0.5, inland);
	vec3 damp = mix(sand * 0.91, vec3(0.48, 0.62, 0.53), 0.26);
	vec3 color = mix(sand, damp, wash * 0.65);
	float edge = (1.0 - smoothstep(0.0, 0.7, abs(inland - reach))) * step(0.50, variation);
	return mix(color, vec3(0.73, 0.81, 0.70), edge * arrival * 0.38);
}
