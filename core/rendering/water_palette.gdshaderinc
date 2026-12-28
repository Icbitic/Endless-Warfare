#ifndef ISLAND_WATER_PALETTE
#define ISLAND_WATER_PALETTE

// Display-space paint shared by the surface, submerged objects and map.
vec3 sea_pigment(float depth) {
	vec3 shelf = mix(vec3(135.0,184.0,165.0),vec3(100.0,159.0,154.0),smoothstep(0.0,11.0,depth)) / 255.0;
	vec3 channel = vec3(84.0, 141.0, 146.0) / 255.0;
	vec3 offshore = vec3(65.0, 112.0, 134.0) / 255.0;
	return mix(mix(shelf, channel, smoothstep(1.0, 23.0, depth)), offshore, smoothstep(24.0, 110.0, depth));
}

vec3 water_column_pigment(float depth, float pond, float clarity) {
	vec3 pond_ink = mix(vec3(0.277, 0.426, 0.396), vec3(0.46, 0.64, 0.565),
		0.24 * clarity + 0.76 * (1.0 - smoothstep(0.25, 3.5, depth)));
	return mix(sea_pigment(depth), pond_ink, pond);
}

vec3 submerged_pigment(vec3 paint, float signed_depth) {
	float depth = abs(signed_depth);
	float clarity = exp2(-depth * 0.11);
	vec3 water = water_column_pigment(depth, float(signed_depth < 0.0), clarity);
	return mix(paint * vec3(0.74, 0.86, 0.88), water, 0.99 - 0.54 * clarity);
}

#endif
