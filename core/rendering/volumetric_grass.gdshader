// Authored alpha silhouettes with raised blade receivers. Shadow lookup
// follows the rendered height, preserving the original meadow's grassy fringe.
shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled, skip_vertex_transform;

#include "res://core/rendering/grass_motion.gdshaderinc"
#include "res://core/rendering/pixel_palette.gdshaderinc"
#include "res://core/rendering/world_lighting.gdshaderinc"
#include "res://core/rendering/terrain_patterns.gdshaderinc"
#include "res://core/rendering/contact_occlusion.gdshaderinc"
#include "res://core/rendering/meadow.gdshaderinc"
#include "res://core/rendering/island_ground.gdshaderinc"
#include "res://core/rendering/weather_surface.gdshaderinc"
uniform sampler2D grass_round : filter_nearest, repeat_disable;
uniform sampler2D grass_thin : filter_nearest, repeat_disable;
uniform vec3 object_sun = vec3(-0.447, 0.639, -0.624);
uniform bool foliage_lighting = true;
uniform int environment_debug = 0;
varying flat vec4 tuft;
varying vec2 meadow_point;
varying float pixel_height;
varying flat float turned_blades;
varying float blade_snow;
varying vec3 blade_pigment;
varying float reference_gain;
varying flat vec2 blade_direction;
varying vec3 contact_point;
varying flat vec4 blade_rect;
varying float ambient_visibility;

void vertex() {
	tuft = INSTANCE_CUSTOM;
	blade_direction = vec2(cos(tuft.z * TAU), sin(tuft.z * TAU));
	vec3 origin = MODEL_MATRIX[3].xyz;
	vec2 root = vec2(origin.x, origin.z / 1.2207745888);
	float length_y = length(MODEL_MATRIX[1].xyz);
	float height = 1.0 - UV.y;
	vec2 bend = grass_bend(root);
	// Physical contact can turn the upper surface of wide blades.
	turned_blades = tuft.w < 0.5 ? smoothstep(0.36, 0.64, tuft.y) * smoothstep(0.13, 0.52, bend.x) : 0.0;
	vec3 right = normalize(cross(vec3(0.0, 1.0, 0.0), MAIN_CAM_INV_VIEW_MATRIX[2].xyz));
	float width = length(MODEL_MATRIX[0].xyz);
	blade_rect = vec4(root.x, root.y - origin.y * 0.573576436, width, length_y * 0.573576436);
	vec3 world = origin + right * VERTEX.x * width + vec3(0.0, VERTEX.y * length_y, 0.0);
	world.xz += bend * height * height;
	contact_point = vec3(world.x - contact_origin.x, world.y, world.z / 1.2207745888 - contact_origin.y);
	// Match the pigment directly beneath each projected blade pixel. Sampling
	// only at the root stamped conspicuous flat blobs over subtle ground art.
	meadow_point = vec2(world.x, world.z / 1.2207745888 - world.y * 0.573576436);
	if (IN_SHADOW_PASS) { world = (shadow_grid * vec4(world, 1.0)).xyz; }
	VERTEX = (VIEW_MATRIX * vec4(world, 1.0)).xyz;
	// Short blades carry the meadow pigment. Sort that paint on the meadow
	// plane so it cannot punch holes in a rock or a fallen twig. The actual
	// raised VERTEX still receives moving light.
	vec3 raster = VERTEX;
	if (!IN_SHADOW_PASS) {
		raster.z -= (world.y - origin.y) / INV_VIEW_MATRIX[2].y;
	}
	// Adjacent planting lanes get distinct subpixel depths. Even
	// overlapping blades keep their draw order as camera depth changes.
	vec2 lane = floor(root / vec2(2.0, 4.0));
	float priority = mod(lane.x, 3.0) + 3.0 * mod(lane.y, 2.0);
	raster.z += (priority + 1.0) * (0.04 / 6.0);
	POSITION = PROJECTION_MATRIX * vec4(raster, 1.0);
	NORMAL = normalize((VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	pixel_height = height * length_y * 0.573576436;
}

void fragment() {
	// Half-step zoom strides put sample centres on quarter art pixels.
	// Use that same point for mask and light, and a native-pixel height.
	float y = round(contact_point.y * 2.0) * 0.5;
	// The scattered blades represent a continuous turf. Keep each tip's
	// light sample within its tuft, even at grazing sun angles.
	vec2 slope = object_sun.xz / max(object_sun.y, 0.05) * vec2(1.0, 0.8191520443) - vec2(0.0, 0.573576436);
	y = min(y, blade_rect.z / max(length(slope), 0.001));
	vec2 sample_at = round(meadow_point * 8.0) * 0.125;
	vec3 pixel = vec3(sample_at.x, y, (sample_at.y + y * 0.573576436) * 1.2207745888);
	LIGHT_VERTEX = (VIEW_MATRIX * (shadow_grid * vec4(pixel, 1.0))).xyz;
	world_reflected = vec4(0.0);
	ALBEDO = vec3(1.0);
	// Buried short blades contribute no colour or depth. Reject them before
	// atlas, contact lighting, terrain pigment and snow-tone evaluation.
	if (weather_snow_cover >= 0.25 && environment_debug == 0) {
		vec3 snow_field = island_ground_snow_field(meadow_point-island_ground_origin);
		if (weather_snow_coverage(presentation_point(meadow_point),snow_field.x) >= 1.0) { discard; }
	}
	// A whole five-leaf source clump shrunk to two native pixels loses its
	// thin stems. Sample the source's tall central blade for short cover.
	vec2 mask_uv = interactor_count == 0 ? vec2(0.5, 1.0) + (sample_at - blade_rect.xy) / blade_rect.zw : UV;
	vec2 short_uv = vec2(mix(0.52, 0.70, mask_uv.x), mask_uv.y);
	ALPHA = tuft.w < 0.5 ? texture(grass_round, mask_uv).r : texture(grass_thin, short_uv).r;
	if (ALPHA < 0.75 || environment_debug == 3) { discard; }
	// Low cover has leaf relief in denser patches, rather than copying a
	// flat camouflage swatch. Keep its reference-sun response subtle and
	// give opposing suns the same geometric, world-space blade normals.
	vec3 normal = normalize(vec3((mask_uv.x - 0.5) * 0.8, 1.0, (0.5 - mask_uv.y) * 0.35));
	normal.xz = mat2(blade_direction, vec2(-blade_direction.y, blade_direction.x)) * normal.xz;
	vec3 reference_sun = normalize(vec3(-0.7, 1.0, -0.8 * 1.2207745888));
	reference_gain = 0.65 + max(dot(normal, reference_sun), 0.0) * 0.35;
	NORMAL = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
	ALPHA_SCISSOR_THRESHOLD = 0.75;
	ambient_visibility = 1.0;
	if (ambient_occlusion && foliage_lighting && environment_debug == 0) {
		ambient_visibility = contact_visibility(contact_point.xz, contact_point.y);
	}
	blade_pigment = island_ground_pigment(meadow_point - island_ground_origin, meadow_color(presentation_point(meadow_point)));
	ALPHA *= island_ground_grass(meadow_point - island_ground_origin);
	if (weather_rain > 0.00001 && environment_debug == 0) {
		vec2 local = meadow_point - island_ground_origin;
		float exposure = 1.0 - island_ground_shelter(local);
		float receptivity = island_ground_pooling(local);
		vec2 bank_normal;
		ALPHA *= 1.0 - weather_puddle(presentation_point(meadow_point),exposure,receptivity,bank_normal).x;
	}
	vec3 world_pigment = blade_pigment;
	blade_snow = 0.0;
	if (weather_snow_cover > 0.00001 && environment_debug == 0) {
		vec3 snow_field = island_ground_snow_field(meadow_point-island_ground_origin);
		vec4 snow_surface = weather_ground_snow(presentation_point(meadow_point),snow_field,object_sun.xz);
		blade_snow = snow_surface.a;
		ALPHA *= 1.0 - step(0.25,weather_snow_cover) * blade_snow;
		world_pigment = mix(world_pigment,palette_source(snow_surface.rgb),blade_snow);
	}
	world_ambient_base = palette_linear(world_pigment) * WORLD_SKY_FILL * ambient_visibility;
	if (environment_debug == 0) { EMISSION = foliage_lighting ? world_ambient_emission() : world_emission_input(palette_linear(world_pigment)); }
	SPECULAR = 0.0;
	ROUGHNESS = 1.0;
}

void light() {
	if (!foliage_lighting && environment_debug == 0) { DIFFUSE_LIGHT = vec3(0.0); } else {
	float lit = foliage_lighting ? ground_shadow_light(ATTENUATION) : 1.0;
	// One native-pixel shadow decision matches the ground. The actual
	// moving blade height, rather than a soft colour ramp, supplies detail.
	vec3 source_pigment = mix(blade_pigment,palette_source(weather_snow_ink(1.0)),blade_snow);
	vec3 pigment = palette_linear(source_pigment);
	float facing = max(dot(NORMAL, LIGHT), 0.0);
	float gain = foliage_lighting ? (0.65 + facing * 0.35) / max(reference_gain, 0.01) : 1.0;
	// A small sunlit leaf response reveals short grass over quiet ground.
	// Fully shaded interiors keep the common meadow pigment, while actual
	// raised tips can catch the sun around the cast-shadow boundary.
	float leaf_tip = foliage_lighting ? step(0.55, 1.0 - UV.y) : 0.0;
	DIFFUSE_LIGHT += pigment * meadow_palette_response(source_pigment, lit, ambient_visibility, leaf_tip, gain);
	if (blade_snow > 0.0) {
		vec3 snow_light = contact_illumination(pigment * vec3(0.52,0.61,0.70),pigment * gain,lit,ambient_visibility);
		DIFFUSE_LIGHT = mix(DIFFUSE_LIGHT,snow_light,blade_snow);
	}
	float sheen = turned_blades * leaf_tip * lit * ambient_visibility * (1.0 - blade_snow) * (1.0 - 0.65 * weather_rain);
	DIFFUSE_LIGHT *= vec3(1.0) + vec3(0.14, 0.105, 0.025) * sheen;
	DIFFUSE_LIGHT *= mix(1.0, island_ground_gain(meadow_point - island_ground_origin, normalize(object_sun)), lit);
	if (environment_debug == 0) { DIFFUSE_LIGHT = world_direct_light(DIFFUSE_LIGHT, LIGHT_COLOR, ground_exposure(world_daylight_gain, geographic_climate)); }
	if (environment_debug == 1) { DIFFUSE_LIGHT = vec3(1.0 - step(0.55, ATTENUATION)); }
	if (environment_debug == 2) { DIFFUSE_LIGHT = vec3(pixel_height / 16.0, 0.0, 1.0); }
	}
}
