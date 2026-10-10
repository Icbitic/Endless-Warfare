// Layered pixel water, adapted from Jess::codes' caustics / highlights approach.
// The two authored masks are credited in asset/water/LICENSE-Jess-Hammer.txt.
// Integer UV cycles over 65,536 world pixels preserve floating-origin seams.
uniform bool water_effects = true;
uniform bool water_reflections = true;
uniform bool water_coverage_debug = false;
uniform bool water_wave_debug = false;
uniform sampler2D water_field : filter_linear, repeat_disable;
uniform sampler2D water_noise : filter_linear, repeat_enable;
uniform sampler2D water_caustics : filter_nearest, repeat_enable;
uniform sampler2D water_caustic_highlights : filter_nearest, repeat_enable;

#include "res://core/rendering/water_waves.gdshaderinc"

vec2 water_field_uv(vec2 local_point) {
	return ((floor(local_point) + vec2(0.5)) / 8.0 + vec2(1.0)) / 34.0;
}

float water_clock() {
	// Continuous time on discrete world pixels. This four-minute cycle divides
	// Godot's default TIME rollover and the foliage cycle, avoiding clock jumps.
	return environmental_animation ? mod(animation_time < 0.0 ? TIME : animation_time, 240.0) : 0.0;
}

vec2 water_flow(vec2 point, float t) {
	return texture(water_noise, point / 256.0 + vec2(t, -t) / 120.0).rg * 2.0 - 1.0;
}

vec3 water_surface(vec2 point, vec2 field_uv, vec3 bed, float beach, out vec2 distortion, out float reflection_amount) {
	vec4 field = texture(water_field, field_uv);
	// Nearest-basin identity extends onto the bank, so pond run-up stays quiet.
	float pond = step(0.5, field.b);
	float shore = (field.g - 0.5) * 224.0;
	float t = water_clock();
	float depth = field.r * field.r * 128.0;
	vec2 broad = texture(water_noise, point / 512.0).rg;
	WaterMotion motion = water_motion(point, shore, depth, pond, t, broad);
	float coverage = mix(1.0, step(0.0, motion.edge), beach);
	distortion = vec2(0.0);
	reflection_amount = 0.0;
	if (water_coverage_debug) { return vec3(coverage, motion.wet * beach, beach); }
	if (water_wave_debug) { return vec3(motion.foam, motion.face, coverage); }
	vec3 damp = mix(bed * 0.82, vec3(0.38, 0.53, 0.46), 0.08);
	vec3 exposed = mix(bed, damp, motion.wet);
	if (coverage < 0.5) { return exposed; }
	depth = mix(depth, 0.2 + max(0.0, motion.edge) * 0.18, beach);
	vec2 flow = water_flow(point, t);

	// Absorption suggests a submerged bed, with a gentle gradient instead of
	// four oversized depth terraces. Ponds have a greener, smaller depth range.
	vec3 shallow = mix(vec3(0.39, 0.69, 0.63), vec3(0.38, 0.60, 0.49), pond);
	vec3 body = mix(vec3(0.24, 0.49, 0.55), vec3(0.23, 0.43, 0.37), pond);
	vec3 deep = mix(vec3(0.19, 0.38, 0.47), vec3(0.21, 0.40, 0.35), pond);
	float transmission = floor(exp2(-depth * mix(0.15, 0.65, pond)) * 12.0) / 12.0;
	vec3 color = mix(body, shallow, transmission);
	color = mix(color, deep, floor((1.0 - exp2(-depth / 45.0)) * 8.0) / 8.0 * (1.0 - pond));
	float bottom = transmission * (0.65 + 0.35 * step(0.5, broad.g));
	color = mix(color, vec3(0.60, 0.67, 0.47), bottom * mix(0.12, 0.08, pond));
	// The same surface covers the sand, with its original grain visible beneath
	// a thin sheet of water. The coverage edge itself is a hard native pixel.
	color = mix(color, bed, beach * mix(0.30, 0.48, 1.0 - step(2.0, motion.edge)));

	// Authored caustic cells and their bright junctions share a distorted UV.
	// An independent advected field fades patches, avoiding a sliding wallpaper.
	vec2 caustic_u = mix(vec2(109.0, 13.0), vec2(167.0, 19.0), pond);
	vec2 caustic_v = mix(vec2(-11.0, 113.0), vec2(-17.0, 173.0), pond);
	vec2 caustic_uv = vec2(dot(point, caustic_u), dot(point, caustic_v)) / 65536.0
		+ flow * mix(0.020, 0.012, pond) + vec2(t, t) / 240.0;
	float caustic = step(0.5, texture(water_caustics, caustic_uv).a);
	float highlight = step(0.5, texture(water_caustic_highlights, caustic_uv).a);
	float fade = texture(water_noise, point / 512.0 + vec2(-t, t * 2.0) / 240.0).r;
	fade = floor(smoothstep(0.32, 0.72, fade) * 3.0) / 3.0;
	float caustic_visibility = fade * mix(0.18, 0.16, pond) * floor(exp2(-depth * 0.13) * 4.0) / 4.0;
	color = mix(color, vec3(0.60, 0.84, 0.74), caustic * caustic_visibility);
	color = mix(color, vec3(0.76, 0.88, 0.74), highlight * caustic_visibility);

	color *= 1.0 + (floor((motion.height * 0.5 + 0.5) * 4.0) / 4.0 - 0.5) * mix(0.075, 0.018, pond);
	// Unequal integer frequencies break obvious short-period tiling in wide
	// ocean views, while still meeting exactly at the world phase boundary.
	vec2 specular_uv_a = point * vec2(509.0, 2053.0) / 65536.0;
	vec2 specular_uv_b = point * vec2(541.0, 2027.0) / 65536.0;
	float specular_a = texture(water_noise, specular_uv_a + vec2(t, 0.0) / 60.0).b;
	float specular_b = texture(water_noise, specular_uv_b + vec2(-t, t * 0.5) / 120.0).a;
	float glint = smoothstep(0.55, 0.65, specular_a * specular_b);
	glint = floor(glint * 2.0 + 0.001) / 2.0;
	// Glints gather on the swell face instead of sparkling independently of it.
	glint *= mix(step(-0.15, motion.height), 1.0, pond);
	color = mix(color, vec3(0.76, 0.88, 0.74), glint * mix(0.30, 0.24, pond));
	color = mix(color, vec3(0.60, 0.78, 0.71), motion.glint * 0.32);
	color = mix(color, vec3(0.56, 0.78, 0.70), motion.face * 0.30);
	color = mix(color, vec3(0.82, 0.87, 0.73), motion.foam * 0.76);
	float bank = (1.0 - step(2.0, max(0.0, shore))) * pond;
	color *= 1.0 - bank * 0.09;
	distortion = motion.distortion;
	reflection_amount = mix(0.49, 0.68, pond) * (0.82 + 0.18 * broad.r) * (1.0 - motion.foam * 0.8);
	return color;
}
