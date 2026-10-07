shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled;

#include "res://core/rendering/foliage_wind.gdshaderinc"
uniform bool foliage_lighting = true;
uniform int environment_debug = 0;
uniform vec2 map_origin;
uniform int interactor_count = 0;
uniform vec4 interactors[16]; // map X/Y, radius, strength; presentation only
varying vec4 tuft;
varying float blade_height;
varying float pixel_height;

void vertex() {
	tuft = INSTANCE_CUSTOM;
	blade_height = UV.y;
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec2 root = vec2(origin.x, origin.z / 1.2207745888) + map_origin;
	vec2 wind = foliage_wind(root, tuft.x);
	float angle = tuft.z * TAU;
	VERTEX.xz = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle))) * VERTEX.xz;
	float bend = UV.y * UV.y;
	vec2 displacement = vec2(0.0);
	for (int i = 0; i < interactor_count; i++) {
		vec2 delta = root - interactors[i].xy;
		float distance = length(delta);
		float influence = pow(max(0.0, 1.0 - distance / max(interactors[i].z, 0.01)), 2.0) * interactors[i].w;
		displacement += delta / max(distance, 0.1) * influence * 3.8;
	}
	VERTEX.x += (wind.x * 3.2 + displacement.x) * bend;
	VERTEX.z += (wind.y * 3.6 + displacement.y * 1.2207745888) * bend;
	VERTEX.y *= 1.0 - min(length(wind) * 0.16, 0.2) * UV.y;
	VERTEX.y *= 1.0 - min(length(displacement) * 0.1, 0.5) * UV.y;
	pixel_height = VERTEX.y * length(MODEL_MATRIX[1].xyz) * 0.573576436;
	// A broad upward normal blends the meadow into the ground. The leaf's
	// actual moving 3D position is retained for height-correct shadow receiving.
	NORMAL = normalize(vec3(-wind.x * UV.y * 0.45, 1.0, 0.45 - wind.y * UV.y * 0.3));
}

void fragment() {
	// Three meadow palettes, each with three height bands. Avoid thousands of
	// interpolated green shades: the 3D pass still reads as authored pixel art.
	vec3 base = vec3(0.43, 0.53, 0.25);
	vec3 tip = vec3(0.63, 0.71, 0.36);
	if (tuft.y < 0.38) { base = vec3(0.30, 0.41, 0.24); tip = vec3(0.56, 0.69, 0.33); }
	if (tuft.y > 0.61) { base = vec3(0.48, 0.55, 0.26); tip = vec3(0.75, 0.76, 0.40); }
	float band = floor(blade_height * 3.0) / 2.0;
	ALBEDO = mix(base, tip, clamp(band, 0.0, 1.0));
	if (tuft.z > 0.97 && blade_height > 0.83) { ALBEDO = vec3(0.85, 0.79, 0.48); }
	ROUGHNESS = 1.0;
	if (environment_debug > 0) { ALBEDO = vec3(1.0); }
}

void light() {
	float lit = foliage_lighting ? step(0.55, ATTENUATION) : 1.0;
	float facing = dot(NORMAL, LIGHT);
	float band = facing > 0.7 ? 1.0 : (facing > 0.4 ? 0.91 : 0.8);
	vec3 shade = mix(vec3(0.37, 0.52, 0.56), vec3(band), lit);
	DIFFUSE_LIGHT = shade;
	if (environment_debug == 1) { DIFFUSE_LIGHT = vec3(1.0 - lit); }
	if (environment_debug == 2) { DIFFUSE_LIGHT = vec3(pixel_height / 16.0, 0.0, 1.0); }
}
