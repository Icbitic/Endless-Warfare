// The seabed uses the same half-cell display grid as the land atlas. Tile IDs
// and native rounded masks are nearest sampled; optics never blend materials.
uniform sampler2D water_seabed : filter_nearest, repeat_disable;
uniform sampler2D water_seabed_atlas : filter_nearest, repeat_disable;

float water_bed_material(vec2 point, vec2 field_uv) {
	vec2 local_pixel = field_uv * 272.0 - vec2(8.0);
	vec2 tile = floor((local_pixel - vec2(4.0)) / 8.0);
	float key = round(texture(water_seabed, (tile + vec2(1.5)) / 33.0).r * 255.0);
	vec2 atlas_tile = vec2(mod(key, 9.0), floor(key / 9.0));
	vec2 pixel = mod(floor(point) - vec2(4.0), vec2(8.0));
	return round(texture(water_seabed_atlas, (atlas_tile * 8.0 + pixel + vec2(0.5)) / 72.0).r * 2.0);
}

vec3 water_bed_color(float material, vec3 sand, float pond) {
	// A restrained, flat substrate palette. Fine grain is shared with dry sand;
	// there is no animated noise, distance-to-bank colouring or tonal contour.
	float grain = (sand.r - 199.0 / 255.0) * 0.45;
	if (material < 0.5) { return sand * vec3(0.766, 0.806, 0.863); }
	if (material < 1.5) { return mix(vec3(0.34, 0.43, 0.37), vec3(0.30, 0.39, 0.32), pond) + vec3(grain); }
	return mix(vec3(0.29, 0.40, 0.42), vec3(0.32, 0.43, 0.39), pond) + vec3(grain);
}
