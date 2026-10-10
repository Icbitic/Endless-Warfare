// Beach wash uses the same half-cell grid and rounded masks as the terrain.
// Shared corner samples make each tile independent of fragment/chunk order.
// G is the compiled signed mask distance; it supplies a one-pixel foam lip.
float water_tide_mask(float key, vec2 pixel) {
	vec2 atlas_tile = vec2(mod(key, 9.0), floor(key / 9.0));
	return (texture(water_seabed_atlas, (atlas_tile * 8.0 + pixel + vec2(0.5)) / 72.0).g - 0.5) * 16.0;
}

float water_tide_edge(vec2 point, vec2 field_uv, vec2 seed, float t) {
	vec2 local_pixel = field_uv * 272.0 - vec2(8.0);
	vec2 tile = floor((local_pixel - vec2(4.0)) / 8.0);
	vec2 origin = tile * 8.0 + vec2(4.0);
	vec2 world_origin = floor((point - vec2(4.0)) / 8.0) * 8.0 + vec2(4.0);
	// Morph the rounded masks between nearby flood states. Only the signed
	// outline is interpolated: coverage and foam remain whole native pixels,
	// without an eight-pixel pop whenever a corner becomes wet.
	float first_time = floor(t * 6.0) / 6.0;
	vec2 keys = vec2(0.0);
	float weight = 1.0;
	for (int corner = 0; corner < 4; corner++) {
		vec2 offset = vec2(float(corner % 2), float(corner / 2)) * 8.0;
		vec2 uv = ((origin + offset) / 8.0 + vec2(1.0)) / 34.0;
		vec4 field = texture(water_field, uv);
		vec4 coast = texture(water_coast, uv);
		vec2 edge = vec2(water_bank_edge(world_origin + offset, field, coast, seed, first_time),
			water_bank_edge(world_origin + offset, field, coast, seed, first_time + 1.0 / 6.0));
		keys += (vec2(1.0) - step(vec2(0.0), edge)) * 2.0 * weight;
		weight *= 3.0;
	}
	vec2 pixel = mod(floor(point) - vec2(4.0), vec2(8.0));
	return mix(water_tide_mask(keys.x, pixel), water_tide_mask(keys.y, pixel), fract(t * 6.0));
}
