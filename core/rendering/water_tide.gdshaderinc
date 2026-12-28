// Jess's ten authored shoreline poses, selected on the terrain's dual grid.
// Original hold ratios: 3, 1, .5, 1, 1.5, repeated twice. A 2.5-second loop
// fits the long world clock. Sheltered pools keep a fixed shoreline pose.
float water_shore_frame(float t) {
	float tick = mod(t * 5.6, 14.0);
	float half = step(7.0, tick);
	tick -= half * 7.0;
	float frame = tick < 3.0 ? 0.0 : (tick < 4.0 ? 1.0 : (tick < 4.5 ? 2.0 : (tick < 5.5 ? 3.0 : 4.0)));
	return frame + half * 5.0;
}

vec4 water_shore_tile(vec2 point, vec2 field_uv, float t, float pond, float shore) {
	// Keys 0 and 15 are spatially constant authored tiles, in every pose.
	// The 24px bound includes the dual-grid radius, the shore offset and
	// quantized distance-field error. Keep four-corner sampling near water.
	if (water_fast_paths && shore > 24.0) { return vec4(0.0,1.0,1.0,0.0); }
	if (water_fast_paths && shore < -24.0) { return vec4(1.0,0.0,0.0,0.0); }
	vec2 local_pixel = field_uv * 272.0 - vec2(8.0);
	vec2 tile = floor((local_pixel - vec2(4.0)) / 8.0);
	vec2 origin = tile * 8.0 + vec2(4.0);
	float key = 0.0;
	float weight = 1.0;
	for (int corner = 0; corner < 4; corner++) {
		vec2 offset = vec2(float(corner % 2), float(corner / 2)) * 8.0;
		vec2 uv = ((origin + offset) / 8.0 + vec2(1.0)) / 34.0;
		key += step(0.5, texture(water_field, uv).g) * weight;
		weight *= 2.0;
	}
	// RG can move smoothly between samples while BA must keep exact
	// coverage at the native cell and never sample an adjacent frame.
	ivec2 pixel = ivec2(floor(point * 2.0) - vec2(8.0)) & ivec2(15);
	int frame = pond > 0.5 ? 0 : int(water_shore_frame(t));
	ivec2 base = ivec2(0, int(key) * 16) + pixel;
	vec2 pose = texelFetch(water_patterns, base + ivec2(frame * 16,0), 0).ba;
	float footprint = pond > 0.5 ? pose.y : texelFetch(water_patterns, base + ivec2(160,0), 0).a;
	// Height, binary coverage, retained damp footprint. Animation stays in one
	// shoreline cell and never rebuilds meshes or changes terrain data.
	return vec4(pose, footprint, 0.0);
}
