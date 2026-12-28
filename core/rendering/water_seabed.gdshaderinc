// The seabed uses the same half-cell display grid as the land atlas. Tile IDs
// and native rounded masks are nearest sampled, with two painted edge tones.
uniform sampler2D water_seabed : filter_nearest, repeat_disable;

vec4 water_bed_tile(vec2 point, vec2 field_uv) {
	vec2 local_pixel = field_uv * 272.0 - vec2(8.0);
	vec2 tile = floor((local_pixel - vec2(4.0)) / 8.0);
	float key = round(texture(water_seabed, (tile + vec2(1.5)) / 33.0).r * 255.0);
	vec2 atlas_tile = vec2(mod(key, 9.0), floor(key / 9.0));
	vec2 pixel = mod(floor(point * 2.0) - vec2(8.0), vec2(16.0));
	return texelFetch(terrain_patterns, ivec2(atlas_tile * 16.0 + pixel), 0);
}

vec3 water_bed_color(float material, vec3 sand, float pond) {
	// A restrained, flat substrate palette. Fine grain is shared with dry sand;
	// there is no animated noise, distance-to-bank colouring or tonal contour.
	float grain = (sand.r - 199.0 / 255.0) * 0.45;
	if (material < 0.5) { return sand * vec3(0.766, 0.806, 0.863); }
	if (material < 1.5) { return mix(vec3(0.34, 0.43, 0.37), vec3(0.30, 0.39, 0.32), pond) + vec3(grain); }
	return mix(vec3(0.29, 0.40, 0.42), vec3(0.32, 0.43, 0.39), pond) + vec3(grain);
}

vec3 water_bed_paint(float material, vec3 sand, float pond, float depth, float sheet, float sheet_depth, vec3 bank, float receiver) {
	// Offshore sediment differences stay below the contrast of the shallow
	// shelf. Small deeper patches must not read as black streaks on the surface.
	float sediment = material < 0.5 ? 1.5 : (material < 1.5 ? mix(14.0, 2.5, pond) : mix(24.0, 4.0, pond));
	float optical_depth = sediment + min(depth, 32.0) * mix(0.55, 0.24, pond);
	optical_depth = mix(optical_depth, sheet_depth, sheet);
	float visible = exp2(-optical_depth * mix(0.16, 0.24, pond));
	vec3 body = water_column_pigment(depth, pond, visible);
	vec3 substrate = mix(water_bed_color(material, sand, pond), bank, receiver);
	return mix(body, substrate, visible * mix(0.24, 0.40, pond));
}
