uniform bool environmental_animation = true;
uniform float animation_time = -1.0;
uniform float wind_strength = 1.0;
uniform vec2 presentation_origin = vec2(0.0);

vec2 presentation_point(vec2 point) {
	return mod(point + presentation_origin, vec2(65536.0));
}

float foliage_clock() {
	return mod(animation_time < 0.0 ? TIME : animation_time, 16.0);
}

vec2 foliage_wind(vec2 root, float phase) {
	// World-space travelling gusts plus a smaller crosswind. Quantize time per
	// tuft, as in Dylearn's staggered animation, while keeping roots stationary.
	float t = floor((foliage_clock() + phase / 12.0) * 12.0) / 12.0;
	float wave = sin(dot(root, vec2(0.024, 0.017)) - t * TAU / 8.0);
	float gust = 0.35 + 0.65 * pow(0.5 + 0.5 * sin(dot(root, vec2(0.011, -0.009)) - t * TAU / 16.0), 2.0);
	float flutter = sin(dot(root, vec2(0.15, 0.09)) + phase * TAU - t * TAU / 2.0) * 0.10;
	return vec2(wave * gust + flutter, sin(dot(root, vec2(-0.013, 0.021)) - t * TAU / 8.0) * 0.38) * wind_strength * float(environmental_animation);
}
