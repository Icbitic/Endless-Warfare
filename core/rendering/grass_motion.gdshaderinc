#include "res://core/rendering/vegetation_wind.gdshaderinc"
uniform vec2 map_origin;
uniform int interactor_count = 0;
uniform vec4 interactors[16];

vec2 grass_bend(vec2 root) {
	// Only physical contact can displace grass. A breeze never changes its pose.
	vec2 bend = vec2(0.0);
	for (int i = 0; i < interactor_count; i++) {
		vec2 delta = root + map_origin - interactors[i].xy;
		float distance = length(delta);
		float influence = pow(max(0.0, 1.0 - distance / max(interactors[i].z, 0.01)), 2.0) * interactors[i].w;
		bend += delta / max(distance, 0.1) * influence * 3.8;
	}
	return bend;
}
