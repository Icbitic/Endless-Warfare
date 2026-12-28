uniform vec2 cloud_sun_slope = vec2(-0.7, -0.8);
varying float cloud_path_height;

vec3 cloud_ground_projection(vec3 point) {
	return vec3(point.x - cloud_sun_slope.x * point.y, 0.0,
		point.z - cloud_sun_slope.y * 1.2207745888 * point.y);
}

float cloud_mask_height(vec3 point, float altitude, float scale, float chance) {
	// Vary optical thickness at the moving position. Scaling wind travel by
	// cover would tow clouds across the whole map as the weather changes.
	float half_band = 0.5 * cloud_cover_softness;
	float density = half_band > 0.000005 ? smoothstep(chance - half_band, chance + half_band, cloud_coverage) : 1.0;
	// Encode altitude relative to the layer to keep both face sums small.
	return density * (0.25 + (point.y - altitude) / scale * 0.30);
}

vec3 cloud_mask_colour(float height, bool front) {
	// Each crossing contributes its height to the corresponding face sum.
	// Their difference gives the thickness of all cloud layers on this ray.
	return front ? vec3(0.0, height, 0.0) : vec3(height, 0.0, 0.0);
}

// A continuous warp of the joined surface, shared by cached and ordinary
// casters. It is zero at the reference clock and never splits a cloud into
// independently moving pieces. Source pixels and receiving grids stay fixed.
vec3 cloud_contour_warp(vec3 point, float clock, float scale, float speed, float phase) {
	float time = speed * clock * TAU / (scale * 1.5);
	float a = point.z * 5.0 + phase * TAU;
	float b = point.x * 4.0 - phase * TAU;
	return point + vec3((sin(a + time) - sin(a)) * 0.025, 0.0,
		(sin(b + time * 0.73) - sin(b)) * 0.025);
}
