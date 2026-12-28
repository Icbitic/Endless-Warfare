shader_type spatial;
render_mode specular_disabled, ambient_light_disabled, cull_disabled, skip_vertex_transform;
#include "res://core/rendering/pixel_palette.gdshaderinc"
#include "res://core/rendering/water_palette.gdshaderinc"
#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/woodland_depth.gdshaderinc"
#include "res://core/rendering/world_lighting.gdshaderinc"
#include "res://core/rendering/canopy_neighbours.gdshaderinc"
#include "res://core/rendering/weather_surface.gdshaderinc"

uniform sampler2D prop_art : filter_nearest, repeat_disable;
uniform vec4 prop_light_well = vec4(0.0);
uniform int prop_side = 8;
uniform vec2 object_pixel_root = vec2(4.0, 8.0);
uniform bool foliage_lighting = true;
uniform float prop_pixel_size = 0.5;
uniform vec3 object_sun = vec3(-0.447, 0.639, -0.624);
uniform vec3 reference_sun = vec3(-0.447, 0.639, -0.624);
uniform int object_lobe_count = 0;
uniform vec4 object_lobes[8];
uniform vec4 object_lobe_radii[8];
uniform int prop_motion_mode = 0;
uniform vec4 prop_ink;
uniform int prop_surface = 0;
#include "res://core/rendering/woodland_motion.gdshaderinc"
varying flat vec2 native_pixel;
varying flat float prop_facing;
varying flat float prop_reference;
varying flat float prop_water_depth;
varying flat vec2 weather_position;
varying flat float weather_facing;
varying flat float native_height;
varying vec3 prop_daylight;

#include "res://core/rendering/woodland_paint.gdshaderinc"

void vertex() {
	vec3 facing = NORMAL;
	prop_water_depth = INSTANCE_CUSTOM.y * 32.0;
	vec3 point = (MODEL_MATRIX * vec4(VERTEX,1.0)).xyz;
	weather_position = presentation_point(vec2(point.x,point.z / 1.2207745888));
	weather_facing = (MODEL_NORMAL_MATRIX * NORMAL).y;
	vec3 source_point = VERTEX / prop_pixel_size;
	native_height = source_point.y;
	native_pixel = floor(vec2(source_point.x + object_pixel_root.x,
		object_pixel_root.y - dot(source_point, vec3(0.0, 0.5735764364, -0.8191520443))));
	vec3 center = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 raster = center + vec3(UV.x - 0.5, 0.5 - UV.y, 0.0) * prop_pixel_size;
	vec3 root_view = (VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0)).xyz;
	// Project the authored rows into the mirror. Fitted heights can make
	// neighbouring rows overlap when viewed from below.
	bool mirror = INV_VIEW_MATRIX[2].y < 0.0;
	if (mirror) {
		center.xy = root_view.xy + vec2(native_pixel.x + 0.5 - object_pixel_root.x,object_pixel_root.y - native_pixel.y - 0.5) * prop_pixel_size;
		raster.xy = center.xy + vec2(UV.x - 0.5,0.5 - UV.y) * prop_pixel_size;
	}
	prop_bronze = 0.0;
	if (prop_motion_mode > 0) {
		vec2 address = presentation_point(vec2(MODEL_MATRIX[3].x, MODEL_MATRIX[3].z / 1.2207745888));
		if (prop_motion_mode == 5) { prop_bronze = bracken_patch(address); }
		if (!mirror && (prop_motion_mode == 12 || prop_motion_mode == 13)) {
			vec4 move = cloth_motion(prop_motion_mode, address, native_pixel, UV, prop_ink,
				length(MODEL_MATRIX[0].xyz)) * prop_pixel_size;
			center.xy += move.xy;
			raster.xy += move.zw;
		}
	}
	raster.z = woodland_depth(root_view, raster.y, INSTANCE_CUSTOM.x);
	bool frozen = plant_under_ice(MODEL_MATRIX[3].xyz, prop_water_depth, prop_motion_mode);
	if (frozen && prop_motion_mode != 7 && prop_surface != PROP_SUBMERGED) {
		frozen = false;
		prop_water_depth = 0.0;
	}
	POSITION = frozen
		? vec4(2.0, 2.0, 2.0, 1.0) : PROJECTION_MATRIX * vec4(raster, 1.0);
	vec3 direction = normalize(object_sun);
	vec3 local_direction = inverse(mat3(MODEL_MATRIX)) * direction;
	float exit_distance = 0.0;
	for (int i = 0; i < 8; i++) {
		if (i >= object_lobe_count) { break; }
		vec3 radius = object_lobe_radii[i].xyz + vec3(0.25);
		vec3 p = (VERTEX - object_lobes[i].xyz) / radius;
		vec3 d = local_direction / radius;
		float a = dot(d, d);
		float b = dot(p, d);
		float discriminant = b * b - a * (dot(p, p) - 1.0);
		if (discriminant >= 0.0) { exit_distance = max(exit_distance, (-b + sqrt(discriminant)) / a); }
	}
	exit_distance += 0.5;
	canopy_neighbour_visibility = 1.0;
	if (canopy_local_shadows && directional_shadows_enabled && INSTANCE_CUSTOM.w > 0.5) {
		canopy_neighbour_visibility = canopy_segment_visibility(VERTEX, local_direction, exit_distance,
			int(INSTANCE_CUSTOM.z + 0.5), int(INSTANCE_CUSTOM.w + 0.5), 1.0);
	}
	// The paint already contains its own shape shading; query other objects only.
	VERTEX = center + (VIEW_MATRIX * vec4(direction * exit_distance, 0.0)).xyz;
	prop_facing = 0.65 + 0.35 * max(0.0, dot(facing, local_direction));
	prop_reference = 0.65 + 0.35 * max(0.0, dot(NORMAL, normalize(reference_sun)));
	NORMAL = normalize(MODELVIEW_NORMAL_MATRIX * facing);
}

void fragment() {
	LIGHT_VERTEX = shadow_probe(VERTEX, VIEW_MATRIX, INV_VIEW_MATRIX);
	ivec2 address = clamp(ivec2(native_pixel), ivec2(0), ivec2(prop_side - 1));
	float raster_step = 2.0 * INV_PROJECTION_MATRIX[0].x / (VIEWPORT_SIZE.x * prop_pixel_size);
	prop_daylight = woodland_paint(prop_art, address, ivec2(0), prop_side, raster_step,
		weather_position, weather_facing, native_height, prop_surface, prop_water_depth, object_sun.xz);
	world_ambient_base = prop_daylight * WORLD_SKY_FILL;
	world_reflected = vec4(0.0);
	ALBEDO = vec3(1.0);
	EMISSION = foliage_lighting ? world_ambient_emission() : world_emission_input(prop_daylight);
	if (foliage_lighting && world_twilight.w > 0.0) {
		EMISSION += fixture_emission(prop_light_well, vec2(address), prop_daylight);
	}
	SPECULAR = 0.0;
	ROUGHNESS = 1.0;
}

void light() {
	if (foliage_lighting) {
		float visibility = directional_shadows_enabled ? pixel_shadow_light(min(ATTENUATION, canopy_neighbour_visibility)) : 1.0;
		vec3 lit = prop_daylight * prop_facing / prop_reference;
		vec3 shade = palette_srgb_to_linear(world_linear_to_srgb(lit) * CAST_SHADE);
		DIFFUSE_LIGHT += world_direct_light(mix(shade, lit, visibility), LIGHT_COLOR, 1.0);
	}
}
