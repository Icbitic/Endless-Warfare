// Native RGB is the albedo. A moving sun only changes the incident light.
#include "res://core/rendering/world_lighting.gdshaderinc"

vec3 object_diffuse(vec3 normal, vec3 direction, float attenuation) {
	float facing = max(0.0, dot(normalize(normal), direction));
	return mix(vec3(0.48, 0.58, 0.62), vec3(0.76 + 0.34 * facing), attenuation);
}
