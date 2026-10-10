// The seabed uses the same half-cell display grid as the land atlas. Tile IDs
// and native rounded masks are nearest sampled, with two painted edge tones.
uniform sampler2D water_seabed : filter_nearest, repeat_disable;
uniform sampler2D water_seabed_atlas : filter_nearest, repeat_disable;

vec4 water_bed_tile(vec2 point, vec2 field_uv) {
	vec2 local_pixel = field_uv * 272.0 - vec2(8.0);
	vec2 tile = floor((local_pixel - vec2(4.0)) / 8.0);
	float key = round(texture(water_seabed, (tile + vec2(1.5)) / 33.0).r * 255.0);
	vec2 atlas_tile = vec2(mod(key, 9.0), floor(key / 9.0));
	vec2 pixel = mod(floor(point) - vec2(4.0), vec2(8.0));
	return texture(water_seabed_atlas, (atlas_tile * 8.0 + pixel + vec2(0.5)) / 72.0);
}

vec3 water_bed_color(float material, vec3 sand, float pond) {
	// A restrained, flat substrate palette. Fine grain is shared with dry sand;
	// there is no animated noise, distance-to-bank colouring or tonal contour.
	float grain = (sand.r - 199.0 / 255.0) * 0.45;
	if (material < 0.5) { return sand * vec3(0.766, 0.806, 0.863); }
	if (material < 1.5) { return mix(vec3(0.34, 0.43, 0.37), vec3(0.30, 0.39, 0.32), pond) + vec3(grain); }
	return mix(vec3(0.29, 0.40, 0.42), vec3(0.32, 0.43, 0.39), pond) + vec3(grain);
}

vec3 water_bed_paint(float material, vec3 sand, float pond, float sheet, float sheet_depth, vec3 bank, float receiver) {
	float optical_depth = material < 0.5 ? 3.0 : (material < 1.5 ? mix(12.0, 2.5, pond) : mix(40.0, 4.0, pond));
	optical_depth = mix(optical_depth, sheet_depth, sheet);
	float visible = exp2(-optical_depth * mix(0.16, 0.24, pond));
	vec3 deep = mix(vec3(0.13, 0.29, 0.38), vec3(0.23, 0.35, 0.32), pond);
	vec3 shallow = mix(vec3(0.25, 0.49, 0.52), vec3(0.32, 0.45, 0.37), pond);
	vec3 body = mix(deep, shallow, visible);
	vec3 substrate = mix(water_bed_color(material, sand, pond), bank, receiver);
	return mix(body, substrate, visible * mix(0.88, 0.65, pond));
}
