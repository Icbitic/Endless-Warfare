// Layered pixel water, adapted from Jess::codes' caustics / highlights approach.
// The two authored masks are credited in asset/water/LICENSE-Jess-Hammer.txt.
// Integer UV cycles over 65,536 world pixels preserve floating-origin seams.
uniform bool water_effects = true;
uniform bool water_reflections = true;
uniform sampler2D water_field : filter_linear, repeat_disable;
uniform sampler2D water_noise : filter_linear, repeat_enable;
uniform sampler2D water_caustics : filter_nearest, repeat_enable;
uniform sampler2D water_caustic_highlights : filter_nearest, repeat_enable;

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

vec2 water_distortion(vec2 point, float pond, float t) {
	// Mostly horizontal ripples break the silhouette without erasing its root.
	float wave = sin(dot(point, vec2(256.0, 2048.0)) * TAU / 65536.0 - t * TAU / 4.0);
	float cross = sin(dot(point, vec2(-512.0, 1024.0)) * TAU / 65536.0 + t * TAU / 8.0);
	return round(vec2(wave * 1.6 + cross * 0.6, cross * 0.45) * mix(1.0, 0.55, pond));
}

float water_foam(vec2 point, float shore, float t) {
	vec2 noise = texture(water_noise, point / 128.0 + vec2(t, -t) / 240.0).rg;
	// Narrow fronts advance up the distance field. Noise opens gaps in each
	// crest, rather than drawing an unbroken thick ribbon around the whole shore.
	float phase = fract(shore / 26.0 + t / 4.0 + (noise.r - 0.5) * 0.30);
	float front = 1.0 - smoothstep(0.025, 0.075, abs(phase - 0.5));
	float breakup = smoothstep(0.30, 0.52, noise.g);
	float fringe = (1.0 - smoothstep(0.0, 1.4, shore)) * breakup * 0.32;
	return max(front * breakup * (1.0 - smoothstep(4.0, 30.0, shore)), fringe);
}

vec3 water_surface(vec2 point, vec2 field_uv, out vec2 distortion, out float reflection_amount) {
	vec4 field = texture(water_field, field_uv);
	// Basin identity is normalized by coverage at banks, including unloaded ponds.
	float pond = step(0.5, field.b / max(field.a, 0.001));
	float depth = field.r * field.r * 128.0;
	float shore = max(0.0, (field.g - 0.5) * 224.0 - 3.0);
	float t = water_clock();
	vec2 flow = water_flow(point, t);
	vec2 broad = texture(water_noise, point / 512.0).rg;

	// Absorption suggests a submerged bed, with a gentle gradient instead of
	// four oversized depth terraces. Ponds have a greener, smaller depth range.
	vec3 shallow = mix(vec3(0.39, 0.69, 0.63), vec3(0.38, 0.60, 0.49), pond);
	vec3 body = mix(vec3(0.24, 0.49, 0.55), vec3(0.23, 0.43, 0.37), pond);
	vec3 deep = mix(vec3(0.19, 0.38, 0.47), vec3(0.21, 0.40, 0.35), pond);
	float transmission = exp2(-depth * mix(0.15, 0.65, pond));
	vec3 color = mix(body, shallow, transmission);
	color = mix(color, deep, (1.0 - exp2(-depth / 45.0)) * (1.0 - pond));
	float bottom = transmission * (0.65 + 0.35 * broad.g);
	color = mix(color, vec3(0.60, 0.67, 0.47), bottom * mix(0.12, 0.08, pond));

	// Authored caustic cells and their bright junctions share a distorted UV.
	// An independent advected field fades patches, avoiding a sliding wallpaper.
	vec2 caustic_u = mix(vec2(109.0, 13.0), vec2(167.0, 19.0), pond);
	vec2 caustic_v = mix(vec2(-11.0, 113.0), vec2(-17.0, 173.0), pond);
	vec2 caustic_uv = vec2(dot(point, caustic_u), dot(point, caustic_v)) / 65536.0
		+ flow * mix(0.020, 0.012, pond) + vec2(t, t) / 240.0;
	float caustic = texture(water_caustics, caustic_uv).a;
	float highlight = texture(water_caustic_highlights, caustic_uv).a;
	float fade = texture(water_noise, point / 512.0 + vec2(-t, t * 2.0) / 240.0).r;
	fade = floor(smoothstep(0.32, 0.72, fade) * 5.0) / 5.0;
	float caustic_visibility = fade * mix(0.30, 0.19, pond) * exp2(-depth * 0.13);
	color = mix(color, vec3(0.60, 0.84, 0.74), caustic * caustic_visibility);
	color = mix(color, vec3(0.85, 0.93, 0.79), highlight * caustic_visibility * 1.25);

	// Broad, low-contrast swell under a separate pair of counter-moving,
	// horizontally stretched highlight fields. Bright flecks form short ribbons.
	float swell = sin(dot(point, vec2(256.0, 512.0)) * TAU / 65536.0 - t * TAU / 8.0 + flow.x * 0.8);
	color *= 1.0 + swell * mix(0.025, 0.012, pond);
	// Unequal integer frequencies break obvious short-period tiling in wide
	// ocean views, while still meeting exactly at the world phase boundary.
	vec2 specular_uv_a = point * vec2(509.0, 2053.0) / 65536.0;
	vec2 specular_uv_b = point * vec2(541.0, 2027.0) / 65536.0;
	float specular_a = texture(water_noise, specular_uv_a + vec2(t, 0.0) / 60.0).b;
	float specular_b = texture(water_noise, specular_uv_b + vec2(-t, t * 0.5) / 120.0).a;
	float glint = smoothstep(0.55, 0.65, specular_a * specular_b);
	glint = floor(glint * 3.0 + 0.001) / 3.0;
	color = mix(color, vec3(0.80, 0.91, 0.81), glint * mix(0.52, 0.27, pond));
	float foam = water_foam(point, shore, t) * (1.0 - pond);
	color = mix(color, vec3(0.85, 0.92, 0.81), foam * 0.85);
	float bank = (1.0 - smoothstep(0.0, 2.0, shore)) * pond;
	color *= 1.0 - bank * 0.09;
	distortion = water_distortion(point, pond, t);
	reflection_amount = mix(0.49, 0.68, pond) * (0.82 + 0.18 * broad.r) * (1.0 - foam * 0.8);
	return color;
}

vec3 water_swash(vec2 point, vec2 field_uv, vec3 sand) {
	vec4 field = texture(water_field, field_uv);
	float inland = max(0.0, (0.5 - field.g) * 224.0 - 3.0);
	float variation = texture(water_noise, point / 128.0 + vec2(water_clock(), -water_clock()) / 240.0).g;
	float arrival = 0.5 + 0.5 * sin(water_clock() * TAU / 4.0 + (variation - 0.5) * 1.8);
	float reach = 1.0 + arrival * 4.0;
	float wash = 1.0 - smoothstep(reach - 1.0, reach + 0.5, inland);
	vec3 damp = mix(sand * 0.87, vec3(0.39, 0.69, 0.63), 0.22);
	vec3 color = mix(sand, damp, wash * 0.65);
	float edge = (1.0 - smoothstep(0.0, 0.85, abs(inland - reach))) * smoothstep(0.40, 0.65, variation);
	return mix(color, vec3(0.85, 0.92, 0.81), edge * arrival * 0.55);
}
