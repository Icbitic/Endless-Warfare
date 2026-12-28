uniform sampler2D contact_field : filter_linear, repeat_disable;
uniform bool ambient_occlusion = true;
uniform float contact_strength = 0.32;
uniform float canopy_ambient_strength = 0.65;
uniform vec2 contact_origin = vec2(0.0);

float contact_visibility(vec2 chunk_point, float height) {
	// Near-ground solids and elevated crowns have different ambient reach.
	// Both sample world positions, without a camera-dependent depth halo.
	vec2 atlas_size = vec2(258.0, 324.0);
	// Overhanging receivers must not cross from one packed region into another.
	vec2 contact_pixel = clamp(chunk_point + 1.0, vec2(0.5), vec2(257.5));
	vec2 canopy_pixel = clamp(chunk_point / 4.0 + vec2(1.0, 259.0), vec2(0.5, 258.5), vec2(65.5, 323.5));
	float contact = texture(contact_field, contact_pixel / atlas_size).r;
	float canopy = texture(contact_field, canopy_pixel / atlas_size).r;
	float elevation = max(height, 0.0);
	return (1.0 - contact * contact_strength * exp2(-elevation / 2.5))
		* (1.0 - canopy * canopy_ambient_strength * exp2(-elevation / 24.0));
}

vec3 contact_illumination(vec3 ambient, vec3 daylight, float lit, float visibility) {
	// Occlusion removes sky fill, not direct sunlight. Keep the authored
	// daylight response and let real geometry determine cast-shadow coverage.
	// Bound fill by the material's daylight at grazing/back-facing normals.
	vec3 fill = min(ambient, daylight);
	return fill * visibility + (daylight - fill) * lit;
}
