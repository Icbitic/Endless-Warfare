// Texture layering adapted from Jess Hammer's MIT-licensed pixel water.
// Source masks and attribution live in asset/water. All samples land on native
// pixels; distortion changes their position, never their edge softness.
uniform sampler2D water_patterns : filter_nearest, repeat_enable;

vec3 water_pattern_color(vec3 color, vec2 point, vec2 seed, float t, float pond, WaterMotion motion, float shore, float beach, float tide_edge) {
	vec2 pixel = floor(point) + vec2(0.5);
	vec2 movement = texture(water_noise, pixel / 256.0 + seed + vec2(t / 60.0, -t / 80.0)).rg;
	vec2 offset = round((movement - vec2(0.5)) * mix(6.0, 3.0, pond));
	float scale = mix(256.0, 128.0, pond);
	vec2 drift = vec2(-t, t) / 240.0 * mix(2.0, 1.0, pond);
	vec2 pattern_uv = (pixel + offset) / scale + seed + drift;
	vec2 marks = texture(water_patterns, pattern_uv).rg;
	float caustic = step(0.5, marks.r);
	float highlight = step(0.5, marks.g);
	float detail = texture(water_noise, pixel / 64.0 + seed + vec2(-t, t) / 240.0).a;
	highlight *= step(0.60, detail);
	float fade = texture(water_noise, pixel / 512.0 + seed + vec2(t, -t) / 240.0).b;
	float fade_level = step(0.30, fade) * 0.5 + step(0.58, fade) * 0.5;
	float pattern_amount = mix(smoothstep(8.0, 40.0, shore), 1.0, pond);
	vec3 ripple = mix(vec3(0.39, 0.63, 0.65), vec3(0.42, 0.58, 0.50), pond);
	color = mix(color, ripple, caustic * fade_level * pattern_amount * mix(0.07, 0.10, pond));
	color = mix(color, vec3(0.66, 0.77, 0.70), highlight * fade_level * pattern_amount * mix(0.24, 0.22, pond));

	// Jess's opposing noise layers select sparse glints instead of lighting an
	// entire sine-wave face. Two discrete paint values keep each mark readable.
	float a = texture(water_noise, pixel / 512.0 + seed - vec2(t / 80.0, t / 120.0)).r;
	float b = texture(water_noise, pixel / 512.0 + seed + vec2(t / 120.0, t / 80.0)).g;
	float overlay = a < 0.5 ? 2.0 * a * b : 1.0 - 2.0 * (1.0 - a) * (1.0 - b);
	float glint = (1.0 - step(0.17, overlay)) * caustic * step(0.30, fade) * step(0.55, detail);
	color = mix(color, vec3(0.72, 0.81, 0.73), glint * pattern_amount * mix(0.40, 0.24, pond));

	// The simulation supplies a breaking/swash envelope. The moving masks cut
	// it into drawn fragments, with a crisp lip and quieter trailing flecks.
	float beach_zone = beach * (1.0 - smoothstep(8.0, 20.0, shore));
	float foam = step(mix(0.42, 0.15, caustic), motion.foam) * (1.0 - pond) * (1.0 - beach_zone);
	float lip = step(0.60, motion.foam) * highlight * (1.0 - pond) * (1.0 - beach_zone);
	color = mix(color, vec3(0.62, 0.76, 0.68), foam * 0.65);
	color = mix(color, vec3(0.80, 0.86, 0.75), lip * 0.85);
	// A quiet under-stroke and one-pixel cream edge follow the rounded flood
	// tiles. No caustic web or noise fragments break up the beach waterline.
	float alive = step(0.5, motion.runup) * beach_zone;
	float under = (1.0 - step(2.5, tide_edge)) * alive;
	float ink = (1.0 - step(1.25, tide_edge)) * alive;
	color = mix(color, vec3(0.59, 0.68, 0.60), under * 0.45);
	return mix(color, vec3(0.83, 0.85, 0.72), ink * 0.85);
}
