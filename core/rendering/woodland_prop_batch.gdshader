shader_type spatial;
render_mode specular_disabled, ambient_light_disabled, cull_disabled, skip_vertex_transform;
#include "res://core/rendering/pixel_palette.gdshaderinc"
#include "res://core/rendering/water_palette.gdshaderinc"
#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/woodland_depth.gdshaderinc"
#include "res://core/rendering/world_lighting.gdshaderinc"
#include "res://core/rendering/canopy_neighbours.gdshaderinc"
#include "res://core/rendering/weather_surface.gdshaderinc"

uniform sampler2D prop_atlas : filter_nearest, repeat_disable;
uniform sampler2D prop_surfaces : filter_nearest, repeat_disable;
uniform sampler2D prop_shapes : filter_nearest, repeat_disable;
uniform bool foliage_lighting = true;
uniform float prop_pixel_size = 0.5;
uniform vec3 object_sun = vec3(-0.447, 0.639, -0.624);
uniform vec3 reference_sun = vec3(-0.447, 0.639, -0.624);
#include "res://core/rendering/woodland_motion.gdshaderinc"
#include "res://core/rendering/fixture_light.gdshaderinc"
uniform bool street_lights = false;
uniform sampler2D yard_field : filter_nearest, repeat_disable;
uniform ivec2 yard_offset;
varying flat vec2 native_pixel;
varying flat float prop_variant;
varying flat float paint_side;
varying flat float row_light;
varying flat float last_offset;
varying float prop_gain;
varying flat float prop_water_depth;
varying flat vec3 weather_probe;
varying flat vec3 prop_surface;
varying flat vec3 prop_center;
varying flat vec4 prop_site;
varying vec3 prop_daylight;

#include "res://core/rendering/woodland_paint.gdshaderinc"

void vertex() {
	int variant = int(CUSTOM0.z + 0.5);
	vec4 metadata = texelFetch(prop_shapes, ivec2(19, variant), 0);
	prop_variant = CUSTOM0.z;
	prop_site = vec4(CUSTOM1.yz, CUSTOM0.xy / vec2(8.0, 9.766197));
	last_offset = UV2.x;
	float prop_side = metadata.x;
	paint_side = prop_side;
	prop_water_depth = CUSTOM1.x;
	vec3 source_point = VERTEX / prop_pixel_size;
	prop_surface = VERTEX;
	native_pixel = floor(vec2(source_point.x + prop_side * 0.5,
		prop_side - dot(source_point, vec3(0.0, 0.5735764364, -0.8191520443))));
	ivec2 origin = ivec2(metadata.zw);
	vec3 fitted_normal = texelFetch(prop_surfaces, origin + ivec2(native_pixel), 0).xyz;
	vec3 facing = fitted_normal;
	vec3 root = (MODEL_MATRIX * vec4(CUSTOM0.x, CUSTOM1.w, CUSTOM0.y, 1.0)).xyz;
	vec3 point = root + (MODEL_MATRIX * vec4(VERTEX,0.0)).xyz;
	weather_probe.xy = presentation_point(vec2(point.x,point.z / 1.2207745888));
	weather_probe.z = (MODEL_NORMAL_MATRIX * fitted_normal).y;
	vec3 root_view = (VIEW_MATRIX * vec4(root, 1.0)).xyz;
	vec3 center = (MODELVIEW_MATRIX * vec4(VERTEX, 0.0)).xyz + root_view;
	vec3 raster = center + vec3(UV.x - 0.5, 0.5 - UV.y, 0.0) * prop_pixel_size;
	// Project the authored rows into the mirror. Fitted heights can make
	// neighbouring rows overlap when viewed from below.
	bool mirror = INV_VIEW_MATRIX[2].y < 0.0;
	if (mirror) {
		center.xy = root_view.xy + vec2(native_pixel.x + 0.5 - prop_side * 0.5,prop_side - native_pixel.y - 0.5) * prop_pixel_size;
		raster.xy = center.xy + vec2(UV.x - 0.5,0.5 - UV.y) * prop_pixel_size;
	}
	int motion_mode = int(metadata.y + 0.5);
	prop_bronze = 0.0;
	if (motion_mode > 0) {
		vec2 address = presentation_point(vec2(root.x, root.z / 1.2207745888));
		if (motion_mode == 5) { prop_bronze = bracken_patch(address); }
		if (!mirror && (motion_mode == 12 || motion_mode == 13)) {
			vec4 ink = texelFetch(prop_shapes, ivec2(1, variant), 0);
			vec4 move = cloth_motion(motion_mode, address, native_pixel, UV, ink,
				length(MODEL_MATRIX[0].xyz)) * prop_pixel_size;
			center.xy += move.xy;
			raster.xy += move.zw;
		}
	}
	raster.z = woodland_depth(root_view, raster.y, CUSTOM0.w);
	bool frozen = plant_under_ice(root, prop_water_depth, motion_mode);
	// Rain mirrors the whole visible batch. Pads and submerged plants
	// are at or below the waterline. Reeds still emerge through ice.
	bool hidden = false;
	if (mirror || frozen) {
		hidden = motion_mode == 7 || int(texelFetch(prop_shapes, ivec2(0, variant), 0).z) == PROP_SUBMERGED;
		if (frozen) { prop_water_depth = 0.0; }
	}
	POSITION = hidden
		? vec4(2.0, 2.0, 2.0, 1.0) : PROJECTION_MATRIX * vec4(raster, 1.0);
	prop_center = center;
	vec3 local_direction = normalize(object_sun);
	float prop_facing = 0.65 + 0.35 * max(0.0, dot(facing, local_direction));
	float prop_reference = 0.65 + 0.35 * max(0.0, dot(fitted_normal, normalize(reference_sun)));
	row_light = prop_facing / prop_reference;
	NORMAL = normalize(MODELVIEW_NORMAL_MATRIX * facing);
}

float fitted_gain(vec3 normal, vec3 direction) {
	return (0.65 + 0.35 * max(0.0, dot(normal, direction))) /
		(0.65 + 0.35 * max(0.0, dot(normal, normalize(reference_sun))));
}

void fragment() {
	int variant = int(prop_variant + 0.5);
	vec4 metadata = texelFetch(prop_shapes, ivec2(0, variant), 0);
	ivec2 origin = ivec2(metadata.xy);
	float offset = clamp(floor(UV.x + 0.001), 0.0, last_offset);
	ivec2 address = origin + ivec2(native_pixel + vec2(offset, 0.0));
	vec3 surface = prop_surface;
	vec3 center = prop_center;
	vec2 position = weather_probe.xy;
	float up = weather_probe.z;
	prop_gain = row_light;
	vec3 direction = normalize(object_sun);
	if (offset > 0.0) {
		// All centres on this row have the same projected height. The
		// fitted relief moves the receiver along the camera ray.
		vec4 fitted = texelFetch(prop_surfaces, address, 0);
		float height = fitted.w - surface.y;
		vec3 delta = vec3(offset * prop_pixel_size, height, height * 0.7002075382);
		surface += delta;
		center += mat3(VIEW_MATRIX) * delta;
		position += vec2(delta.x, delta.z / 1.2207745888);
		up = fitted.y;
		prop_gain = fitted_gain(fitted.xyz, direction);
	}
	// The camera is orthographic. Use its texel footprint for every row
	// so wind shear and triangle boundaries never retune the ink filter.
	float raster_step = 2.0 * INV_PROJECTION_MATRIX[0].x / (VIEWPORT_SIZE.x * prop_pixel_size);
	vec3 paint = woodland_paint(prop_atlas, address, origin, int(paint_side), raster_step, position,
		up, surface.y / prop_pixel_size, int(metadata.z), prop_water_depth, object_sun.xz);
	float exit_distance = 0.0;
	for (int i = 0; i < 8; i++) {
		if (i >= int(metadata.w + 0.5)) { break; }
		vec3 lobe = texelFetch(prop_shapes, ivec2(2 + i * 2, variant), 0).xyz;
		vec3 radius = texelFetch(prop_shapes, ivec2(3 + i * 2, variant), 0).xyz + vec3(0.25);
		vec3 p = (surface - lobe) / radius;
		vec3 d = direction / radius;
		float a = dot(d, d);
		float b = dot(p, d);
		float discriminant = b * b - a * (dot(p, p) - 1.0);
		if (discriminant >= 0.0) { exit_distance = max(exit_distance, (-b + sqrt(discriminant)) / a); }
	}
	exit_distance += 0.5;
	canopy_neighbour_visibility = 1.0;
	if (canopy_local_shadows && directional_shadows_enabled && prop_site.y > 0.5) {
		canopy_neighbour_visibility = canopy_segment_visibility(surface, direction, exit_distance,
			int(prop_site.x + 0.5), int(prop_site.y + 0.5), 1.0);
	}
	LIGHT_VERTEX = shadow_probe(center + (VIEW_MATRIX * vec4(direction * exit_distance, 0.0)).xyz, VIEW_MATRIX, INV_VIEW_MATRIX);
	prop_daylight = paint;
	world_ambient_base = prop_daylight * WORLD_SKY_FILL;
	world_reflected = vec4(0.0);
	ALBEDO = vec3(1.0);
	EMISSION = foliage_lighting ? world_ambient_emission() : world_emission_input(prop_daylight);
	if (foliage_lighting && world_twilight.w > 0.0) {
		ivec2 cell = clamp(ivec2(floor(prop_site.zw)),ivec2(0),ivec2(31));
		vec4 well = texelFetch(prop_shapes, ivec2(18, variant), 0);
		if (well.w > 0.0) {
			EMISSION += fixture_emission(well, vec2(address - origin), prop_daylight) * wick_energy(cell);
		}
		if (street_lights) {
			// One source per root. Evaluate its direction at the relief of
			// each native paint texel, including the back of an unlit bench.
			int source = int(round(texelFetch(yard_field, cell + yard_offset, 0).a * 255.0));
			if (source != 0) {
				vec2 shift = prop_site.zw - vec2(cell) - 0.5;
				vec3 ray = yard_ray(source, vec3(shift.x,0.0,shift.y) + surface / vec3(8.0,8.0,9.766197));
				vec3 facing = texelFetch(prop_surfaces, address, 0).xyz;
				vec3 glow = yard_light(ray, source <= 49, facing);
				float lit = smoothstep(0.012,0.083,paint.r + paint.g);
				EMISSION += (paint + lit * vec3(0.054,0.038,0.022)) * glow * world_twilight.w * wick_energy(cell + yard_offset_cells(source));
			}
		}
	}
	SPECULAR = 0.0;
	ROUGHNESS = 1.0;
}

void light() {
	if (foliage_lighting) {
		float visibility = directional_shadows_enabled ? pixel_shadow_light(min(ATTENUATION, canopy_neighbour_visibility)) : 1.0;
		vec3 lit = prop_daylight * prop_gain;
		vec3 shade = palette_srgb_to_linear(world_linear_to_srgb(lit) * CAST_SHADE);
		DIFFUSE_LIGHT += world_direct_light(mix(shade, lit, visibility), LIGHT_COLOR, 1.0);
	}
}
