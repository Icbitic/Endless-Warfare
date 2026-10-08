shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled;

#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/pixel_palette.gdshaderinc"
#include "res://core/rendering/meadow.gdshaderinc"
uniform bool foliage_lighting = true;
uniform int environment_debug = 0;
uniform vec2 map_origin;
uniform int interactor_count = 0;
uniform vec4 interactors[16]; // map X/Y, radius, strength; presentation only
varying vec4 tuft;
varying float pixel_height;
varying flat vec2 meadow_root;
varying flat float surface_light;

void vertex() {
	tuft = INSTANCE_CUSTOM;
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec2 root = vec2(origin.x, origin.z / 1.2207745888);
	meadow_root = presentation_point(root);
	vec2 wind = foliage_wind(meadow_root, tuft.x);
	// Each whole cluster has one restrained light tone. Gusts reveal broad
	// waves, without independent bright tips or changing blade-facing bands.
	surface_light = 0.90 + floor(wind.x * 1.5 + 0.5) * 0.10;
	VERTEX.x *= tuft.z > 0.5 ? 1.0 : -1.0;
	VERTEX.x *= 1.0 + wind.y * UV.y * 0.12;
	float bend = UV.y * UV.y;
	vec2 displacement = vec2(0.0);
	for (int i = 0; i < interactor_count; i++) {
		vec2 delta = root + map_origin - interactors[i].xy;
		float distance = length(delta);
		float influence = pow(max(0.0, 1.0 - distance / max(interactors[i].z, 0.01)), 2.0) * interactors[i].w;
		displacement += delta / max(distance, 0.1) * influence * 3.8;
	}
	VERTEX.x += (wind.x * 1.7 + displacement.x) * bend / length(MODEL_MATRIX[0].xyz);
	VERTEX.z += (wind.y * 2.4 + displacement.y) * bend;
	VERTEX.y *= 1.0 - min(length(wind) * 0.16, 0.2) * UV.y;
	VERTEX.y *= 1.0 - min(length(displacement) * 0.1, 0.5) * UV.y;
	pixel_height = VERTEX.y * length(MODEL_MATRIX[1].xyz) * 0.573576436;
	// A broad upward normal blends the meadow into the ground. The leaf's
	// actual moving 3D position is retained for height-correct shadow receiving.
	NORMAL = vec3(0.0, 1.0, 0.0);
}

void fragment() {
	ALBEDO = preserve_atlas_palette(meadow_color(meadow_root));
	ROUGHNESS = 1.0;
	if (environment_debug > 0) { ALBEDO = vec3(1.0); }
}

void light() {
	float lit = foliage_lighting ? step(0.55, ATTENUATION) : 1.0;
	vec3 shade = mix(vec3(0.48, 0.58, 0.62), vec3(surface_light), lit);
	DIFFUSE_LIGHT = shade;
	if (environment_debug == 1) { DIFFUSE_LIGHT = vec3(1.0 - lit); }
	if (environment_debug == 2) { DIFFUSE_LIGHT = vec3(pixel_height / 16.0, 0.0, 1.0); }
}
