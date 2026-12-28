#include "res://core/rendering/shadow_grid.gdshaderinc"
#include "res://core/rendering/daylight_palette.gdshaderinc"
// Each painted native pixel is backed by a fitted 3D surface. Raster
// geometry and the physical shadow probe remain independent.
#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/woodland_depth.gdshaderinc"
#include "res://core/rendering/pixel_palette.gdshaderinc"
#include "res://core/rendering/weather_surface.gdshaderinc"
#ifdef LIGHTLOOM_PAINT_STRIPS
varying float canopy_neighbour_visibility;
#else
#include "res://core/rendering/canopy_neighbours.gdshaderinc"
#endif
// Average neighbouring leaf and outline texels in the same display space
// as the final pixel compositor. Decode the result once for lighting.
uniform sampler2D tree_art : filter_linear, repeat_disable;
uniform ivec2 lightloom_native_size = ivec2(40, 40);
const vec3 TREE_SKY_FILL = SKY_FILL;
uniform float world_ambient_strength = 1.0;
// Diagnostic occlusion control. Actual external shadows still use ATTENUATION.
uniform float lightloom_direct_visibility = 1.0;
// The single painted image contains the canopy shading. This switch controls only
// the external-occluder query; cast shadows on the ground stay enabled.
uniform bool lightloom_receive_external_shadows = true;
// The meadow keeps a green, sky-filled shade swatch instead of falling to
// the darkest ambient. Use the same sRGB colour ratios for external shade;
// visibility, authored self-shading and ground shadows remain independent.
uniform bool lightloom_meadow_shadows = true;
// Diagnostic only: 1 combined, 2 local-neighbour, 3 map, 4 raw map, 5 exposure.
uniform int lightloom_shadow_debug = 0;
uniform bool foliage_lighting = true;
uniform vec3 object_sun = vec3(-0.447, 0.639, -0.624);
uniform bool tree_daylight_pigment = false;
uniform vec3 reference_sun = vec3(-0.447, 0.639, -0.624);
uniform int environment_debug = 0;
uniform int object_lobe_count = 0;
uniform vec4 object_lobes[8];
uniform vec4 object_lobe_radii[8];
// Conservative sampling bounds only; actual casters/neighbour volumes stay
// unchanged. Cover the shadow-map footprint at grazing crown surfaces.
uniform float object_shadow_probe_padding = 0.0;
// Average shadow visibility only, on the unchanged native sprite grid.
uniform bool lightloom_coherent_shadows = false;
// Visible sprite ownership can disagree with intersecting proxy interiors.
// Resolve only the receiving point, along its camera ray; never move paint.
uniform bool lightloom_resolve_neighbour_overlap = true;
// Asset keys already contain shade where this tree blocks its own sunlight.
// Only sun-exposed receiving surfaces can acquire an additional cast shadow.
// This masks external receiving; it never shades or recolours the artwork.
uniform bool lightloom_exposed_receivers = true;
uniform sampler2D lightloom_receiver_field : filter_nearest, repeat_disable;
uniform sampler2D lightloom_shadow_centroids : filter_nearest, repeat_disable;
uniform vec2 object_pixel_root = vec2(18.0, 39.0);
#ifdef LIGHTLOOM_PAINT_STRIPS
uniform sampler2D paint_rows : filter_nearest, repeat_disable;
varying flat vec4 paint_rect;
varying flat vec3 paint_origin;
uniform sampler2D paint_normals : filter_nearest, repeat_disable;
varying flat int strip_probe_base;
varying flat vec3 strip_root_world;
varying flat float strip_pixel_scale;
varying flat vec2 paint_center;
varying flat ivec4 strip_bounds;
varying float lightloom_receiver_exposure;
varying vec2 contact_pixel;
varying vec3 weather_surface_normal;
#else
varying flat float lightloom_receiver_exposure;
varying flat vec2 contact_pixel;
varying flat vec2 rain_surface_pixel;
varying flat float rain_surface_facing;
varying flat vec3 weather_surface_normal;
#endif
varying vec4 canopy_snow;
varying vec3 canopy_paint;
varying flat float leaf_warmth;

#ifndef LIGHTLOOM_CACHED_RECEIVING
varying flat vec3 live_span;
varying flat mat3 live_transform;
varying flat vec3 live_root_view;
vec4 lightloom_receiver(ivec2 pixel) {
	return texelFetch(lightloom_receiver_field, pixel, 0);
}
#include "res://core/rendering/lightloom_receiving.gdshaderinc"
#endif
uniform sampler2D lightloom_cache_visibility : filter_nearest, repeat_disable;
uniform sampler2D lightloom_cache_probes : filter_nearest, repeat_disable;

#ifdef LIGHTLOOM_CACHED_RECEIVING
// The shared centroid texture numbers painted pixels from one, skipping
// transparent gaps. A tree can span multiple rows of the chunk texture.
ivec2 cache_address(int first, int slot) {
	int width = textureSize(lightloom_cache_probes, 0).x;
	int index = first + slot - 1;
	return ivec2(index % width, index / width);
}

// The ray stays in the fixed camera basis, including in the mirror.
vec3 cached_point(vec3 centroid, float travel, float scale) {
	return centroid + vec3(0.0, 0.8191520443, 0.5735764364) * (travel / scale);
}
#endif

#ifdef LIGHTLOOM_PAINT_STRIPS
void vertex() {
	float pixel_scale = length(MODEL_MATRIX[0].xyz);
	vec3 root = MODEL_MATRIX[3].xyz;
	leaf_warmth = grove_warmth(presentation_point(vec2(root.x, root.z / 1.2207745888)));
	strip_pixel_scale = pixel_scale;
	int variant = int(INSTANCE_CUSTOM.z);
	paint_rect = texelFetch(paint_rows, ivec2(0, variant), 0);
	vec4 drawing = texelFetch(paint_rows, ivec2(1, variant), 0);
	paint_origin = drawing.xyz;
	vec4 bounds = texelFetch(paint_rows, ivec2(2, variant), 0);
	UV = mix(bounds.xy, bounds.zw, VERTEX.xy);
	strip_bounds = ivec4(bounds.xzyw) - ivec4(0,1,0,1);
	strip_root_world = root;
	vec3 strip_root_view = (VIEW_MATRIX * vec4(root, 1.0)).xyz;
	paint_center = paint_origin.xy - strip_root_view.xy * vec2(1.0, -1.0) / pixel_scale;
	vec2 painted = vec2(UV.x - paint_origin.x, paint_origin.y - UV.y);
	vec3 raster = strip_root_view + vec3(painted * pixel_scale, 0.0);
	raster.z = woodland_depth(strip_root_view, raster.y, INSTANCE_CUSTOM.x);
	POSITION = PROJECTION_MATRIX * vec4(raster, 1.0);
	VERTEX = raster;
	NORMAL = vec3(0.0, 0.0, 1.0);
	strip_probe_base = int(-INSTANCE_CUSTOM.y) - 1;
}
#else
void vertex() {
	// The fitted centre projects to the exact authored native pixel.
	contact_pixel = floor(vec2(VERTEX.x + object_pixel_root.x,
		object_pixel_root.y - dot(VERTEX, vec3(0.0, 0.5735764364, -0.8191520443))));
	float pixel_scale = length(MODEL_MATRIX[0].xyz);
	vec3 root = MODEL_MATRIX[3].xyz;
	leaf_warmth = grove_warmth(presentation_point(vec2(root.x, root.z / 1.2207745888)));
	vec3 point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	rain_surface_pixel = presentation_point(vec2(point.x,point.z / 1.2207745888));
	// Preserve the existing rain response. Snow alone uses the baked fitted
	// surface normal, rather than treating the whole sprite as a flat top.
	rain_surface_facing = (MODEL_NORMAL_MATRIX * vec3(0.0,1.0,0.0)).y;
	weather_surface_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	vec2 painted = vec2(contact_pixel.x + 0.5 - object_pixel_root.x, object_pixel_root.y - contact_pixel.y - 0.5);
	vec2 corner = vec2(UV.x - 0.5, 0.5 - UV.y);
	vec3 center = (MODELVIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 root_view = (VIEW_MATRIX * vec4(root, 1.0)).xyz;
	vec3 raster = center + vec3(corner * pixel_scale, 0.0);
	// Match the upright strip drawing in the mirror at every rainfall level.
	if (INV_VIEW_MATRIX[2].y < 0.0) {
		raster.xy = root_view.xy + (painted + corner) * pixel_scale;
	}
	// Keep an overlapping crown intact. Fitted surface depths are for light
	// probes, not for weaving the pixels of two neighbouring drawings together.
	raster.z = woodland_depth(root_view, raster.y, INSTANCE_CUSTOM.x);
	POSITION = PROJECTION_MATRIX * vec4(raster, 1.0);
	// Native pigment retains the crown's layered shade. Exit only
	// its actual lobe union, rather than a large bounding sphere that also
	// skipped neighbours at touching crown edges. Stay on the same light ray.
#ifdef LIGHTLOOM_CACHED_RECEIVING
	vec3 direction = normalize(object_sun);
	vec4 centroid = texelFetch(lightloom_shadow_centroids, ivec2(contact_pixel), 0);
	int slot = int(centroid.a);
	ivec2 address = cache_address(int(-INSTANCE_CUSTOM.y) - 1, slot);
	vec4 probe = texelFetch(lightloom_cache_probes, address, 0);
	vec2 visibility = texelFetch(lightloom_cache_visibility, address, 0).rg;
	lightloom_receiver_exposure = visibility.x;
	canopy_neighbour_visibility = visibility.y;
	VERTEX = (MODELVIEW_MATRIX * vec4(cached_point(centroid.xyz, probe.x, pixel_scale), 1.0)).xyz
		+ (VIEW_MATRIX * vec4(direction * probe.y, 0.0)).xyz;
#else
	// Do the uncached trace once per visible sample. Four vertices
	// carry the same ray and many roots are obscured by other trees.
	live_transform = mat3(MODELVIEW_MATRIX);
	live_root_view = MODELVIEW_MATRIX[3].xyz;
	live_span = vec3(INSTANCE_CUSTOM.zw, pixel_scale);
	VERTEX = center;
#endif
	NORMAL = normalize(MODELVIEW_NORMAL_MATRIX * NORMAL);
}
#endif

vec3 lightloom_emission(vec3 linear_value) { return linear_value; }

vec3 lightloom_linear_to_srgb(vec3 value) {
	return mix(12.92 * value, 1.055 * pow(max(value, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055,
		step(vec3(0.0031308), value));
}

vec4 pigment_sample(vec2 position, vec2 size) {
#ifdef LIGHTLOOM_PAINT_STRIPS
	// Keep the linear footprint inside this sprite, even when its last
	// column touches a different drawing in the atlas.
	return texture(tree_art, (paint_rect.xy + clamp(position, vec2(0.5), size - 0.5))
		/ vec2(textureSize(tree_art, 0)));
#else
	return texture(tree_art, position / size);
#endif
}

// A flat field and the snow on a pine see different amounts of sky.
// Warm ridges face up while the overhanging boughs shelter the blue folds.
vec3 snow_ambient(vec3 ink) {
	return ink * SKY_FILL * mix(0.79,1.31,smoothstep(0.42,0.92,ink.r));
}

void fragment() {
	ALBEDO = vec3(1.0);
#ifdef LIGHTLOOM_PAINT_STRIPS
	// All zoom levels resolve coverage on the same native grid.
	contact_pixel = clamp(floor(UV + vec2(0.001)), vec2(strip_bounds.xz), vec2(strip_bounds.yw));
	vec2 size = paint_rect.zw;
	ivec2 pixel = ivec2(paint_rect.xy + contact_pixel);
	// The projected width of one native texel is constant across an
	// orthographic drawing, regardless of how it was triangulated.
	float stride = 2.0 * INV_PROJECTION_MATRIX[0].x / (VIEWPORT_SIZE.x * strip_pixel_scale);
	vec2 brush = paint_center + (FRAGCOORD.xy - 0.5 * VIEWPORT_SIZE) * stride;
#else
	vec2 size = vec2(lightloom_native_size);
	ivec2 pixel = clamp(ivec2(contact_pixel), ivec2(0), lightloom_native_size - ivec2(1));
	vec2 brush = contact_pixel + UV;
	float stride = fwidth(brush.x);
#endif
#ifdef LIGHTLOOM_PAINT_STRIPS
	vec4 centroid = texelFetch(lightloom_shadow_centroids, pixel, 0);
	int slot = int(centroid.a);
	if (slot == 0) { discard; }
	ivec2 address = cache_address(strip_probe_base, slot);
	vec4 probe = texelFetch(lightloom_cache_probes, address, 0);
	vec2 visibility = texelFetch(lightloom_cache_visibility, address, 0).rg;
	lightloom_receiver_exposure = visibility.x;
	canopy_neighbour_visibility = visibility.y;
	// Only registered, uniformly scaled instances use the receiver cache.
	// Carry their scale and root from the vertex into each fitted light ray.
	// The probe, root, and animation are already in world axes. Keeping
	// the ray there also avoids a view-to-world round trip on every leaf.
	vec3 receiver = strip_root_world + cached_point(centroid.xyz, probe.x, strip_pixel_scale) * strip_pixel_scale;
	receiver += normalize(object_sun) * probe.y;
	LIGHT_VERTEX = (VIEW_MATRIX * (shadow_grid * vec4(receiver, 1.0))).xyz;
	weather_surface_normal = vec3(0.0, 1.0, 0.0);
	if (geographic_climate || weather_snow_cover > 0.00001) {
		vec3 fitted = texelFetch(paint_normals, pixel, 0).rgb * 2.0 - vec3(1.0);
		weather_surface_normal = normalize(fitted);
	}
#elif defined(LIGHTLOOM_CACHED_RECEIVING)
	LIGHT_VERTEX = shadow_probe(VERTEX, VIEW_MATRIX, INV_VIEW_MATRIX);
#else
	float pixel_scale = live_span.z;
	vec3 direction = normalize(object_sun);
	mat3 to_local = inverse(live_transform) * mat3(VIEW_MATRIX);
	vec3 local_direction = to_local * direction;
	lightloom_receiver_exposure = lightloom_exposed_receivers
		? lightloom_footprint_exposure(ivec2(contact_pixel), local_direction, pixel_scale) : 1.0;
	// At a silhouette, average only occupied same-material native samples.
	// This represents the receiving footprint without moving the painted quad.
	vec3 receiving_point = lightloom_coherent_shadows
		? texelFetch(lightloom_shadow_centroids, ivec2(contact_pixel), 0).xyz : lightloom_receiver(ivec2(contact_pixel)).xyz;
	canopy_neighbour_visibility = 1.0;
	if (canopy_local_shadows && directional_shadows_enabled && live_span.y > 0.5) {
		int start = int(live_span.x + 0.5);
		int count = int(live_span.y + 0.5);
		// This renderer uses the same fixed 55° camera basis as contact_pixel.
		// Keep the receiver ray independent of zoom/camera-translation rounding.
		vec3 camera_direction = to_local * vec3(0.0, 0.8191520443, 0.5735764364);
		if (lightloom_resolve_neighbour_overlap && lightloom_coherent_shadows) {
			vec4 footprint = lightloom_resolved_neighbour_footprint(ivec2(contact_pixel), local_direction,
				camera_direction, start, count, pixel_scale);
			canopy_neighbour_visibility = footprint.w;
			// Move the map probe consistently with the local footprint. Resolve
			// its centroid once more because an average can re-enter a curved
			// boundary. The old centroid is exact when no sample was corrected.
			receiving_point = lightloom_neighbour_receiver(receiving_point + footprint.xyz,
				camera_direction, start, count, pixel_scale);
		} else if (lightloom_resolve_neighbour_overlap) {
			receiving_point = lightloom_neighbour_receiver(receiving_point, camera_direction, start, count, pixel_scale);
			float distance = object_shadow_exit(receiving_point, local_direction) + 1.5 * pixel_scale;
			canopy_neighbour_visibility = canopy_segment_visibility(receiving_point, local_direction,
				distance, start, count, pixel_scale);
			canopy_neighbour_visibility = mix(1.0, canopy_neighbour_visibility, lightloom_receiver_exposure);
		} else if (lightloom_coherent_shadows) {
			canopy_neighbour_visibility = lightloom_neighbour_visibility(ivec2(contact_pixel), local_direction,
				start, count, pixel_scale);
		} else {
			float distance = object_shadow_exit(receiving_point, local_direction) + 1.5 * pixel_scale;
			canopy_neighbour_visibility = canopy_segment_visibility(receiving_point, local_direction, distance,
				start, count, pixel_scale);
			canopy_neighbour_visibility = mix(1.0, canopy_neighbour_visibility, lightloom_receiver_exposure);
		}
	}
	float exit_distance = object_shadow_exit(receiving_point, local_direction) + 1.5 * pixel_scale;
	vec3 receiving_center = live_transform * receiving_point + live_root_view
		+ (VIEW_MATRIX * vec4(direction * exit_distance, 0.0)).xyz;
	LIGHT_VERTEX = shadow_probe(receiving_center, VIEW_MATRIX, INV_VIEW_MATRIX);
#endif
	// Keep paint and fitted lighting on the same native texel.
	// Only filter a crown when the view shrinks it.
	vec4 ink;
	if (stride > 1.75) {
		// Distant crowns need the pigment from a whole patch of leaves.
		vec2 d = vec2(min(stride, 4.0) * 0.25);
		ink = pigment_sample(brush - d, size) + pigment_sample(brush + d, size)
			+ pigment_sample(brush - vec2(d.x, -d.y), size) + pigment_sample(brush + vec2(d.x, -d.y), size);
		ink *= 0.25;
	} else if (stride > 1.25) {
		ink = pigment_sample(brush, size);
	} else {
		ink = texelFetch(tree_art, pixel, 0);
	}
	// The outer contour belongs to the centre texel. Continue that ink
	// into the transparent part of its footprint to avoid thinning it.
	if (ink.a < 1.0) { ink.rgb += texelFetch(tree_art,pixel,0).rgb * (1.0 - ink.a); }
	canopy_paint = palette_source(ink.rgb);
	if (foliage_lighting) { canopy_paint *= grove_tint(canopy_paint, leaf_warmth); }
	vec3 base = canopy_paint * TREE_SKY_FILL;
	canopy_snow = vec4(0.0);
	// The fitted trunk can have upward-facing texels at the root. Limit
	// canopy snow to the leaf material so bark stays joined to the ground.
	if (environment_debug == 0 && lightloom_shadow_debug == 0 && weather_snow_cover > 0.00001
			&& texelFetch(lightloom_receiver_field, pixel, 0).w == 1.0) {
		vec3 overhead = lightloom_linear_to_srgb(canopy_paint);
		canopy_snow = weather_tree_snow(contact_pixel,weather_surface_normal.y,overhead);
		canopy_snow.rgb = palette_source(canopy_snow.rgb);
		base = mix(base,snow_ambient(canopy_snow.rgb),canopy_snow.a);
	}
	// Add custom ambient exactly once, including when no direct light exists.
	EMISSION = lightloom_shadow_debug == 0 ? lightloom_emission(sky_light(base) * world_ambient_strength) : vec3(0.0);
	if (weather_rain > 0.00001 && environment_debug == 0 && lightloom_shadow_debug == 0) {
		float clock = environmental_animation ? (animation_time < 0.0 ? TIME : animation_time) : 0.0;
#ifdef LIGHTLOOM_PAINT_STRIPS
		vec3 fitted = texelFetch(lightloom_receiver_field, pixel, 0).xyz;
		vec3 point = strip_root_world + fitted * strip_pixel_scale;
		vec2 rain_surface_pixel = presentation_point(vec2(point.x, point.z / 1.2207745888));
		float rain_surface_facing = strip_pixel_scale;
#endif
		float impact = weather_impact(rain_surface_pixel,rain_surface_facing,clock);
		EMISSION += lightloom_emission(palette_srgb_to_linear(vec3(0.28,0.34,0.34) * weather_light) * impact);
	}
	if (!foliage_lighting && lightloom_shadow_debug == 0) {
		vec3 paint = canopy_paint;
		if (weather_snow_cover > 0.00001) {
			paint = mix(paint,canopy_snow.rgb,canopy_snow.a);
		}
		EMISSION = lightloom_emission(paint);
	}
	SPECULAR = 0.0;
	ROUGHNESS = 1.0;
}

void light() {
    if (!foliage_lighting && lightloom_shadow_debug == 0) { DIFFUSE_LIGHT = vec3(0.0); } else {
    vec3 colour = canopy_paint;
#ifdef LIGHTLOOM_PAINT_STRIPS
    if (paint_origin.z < 0.5) { colour = canopy_daylight(colour); }
#else
    if (!tree_daylight_pigment) { colour = canopy_daylight(colour); }
#endif
    vec3 base = canopy_paint * TREE_SKY_FILL;
    float snow_weight = 0.0;
    if (environment_debug == 0 && lightloom_shadow_debug == 0 && weather_snow_cover > 0.00001) {
        snow_weight = canopy_snow.a;
        vec3 ink = canopy_snow.rgb;
        float facing = 0.73 + max(0.0,dot(weather_surface_normal,normalize(object_sun))) * 0.27;
        colour = mix(colour,ink * facing,snow_weight);
        base = mix(base,snow_ambient(canopy_snow.rgb),snow_weight);
    }
    vec3 direct = colour - base;
    // Continue the same cast shadow across soil, shrubs and canopy.
    // Exposure and the fitted foliage coverage still soften the light
    // within the crown, independent of shadow-map interpolation.
    float map_visibility = mix(1.0, ground_shadow_light(ATTENUATION), lightloom_receiver_exposure);
    float visibility = lightloom_receive_external_shadows
        ? min(map_visibility, pixel_shadow_light(canopy_neighbour_visibility)) : 1.0;
    visibility *= lightloom_direct_visibility;
    if (lightloom_shadow_debug > 0) {
        float value = lightloom_shadow_debug == 5 ? lightloom_receiver_exposure
            : (lightloom_shadow_debug == 1 ? visibility
            : (lightloom_shadow_debug == 2 ? canopy_neighbour_visibility
            : (lightloom_shadow_debug == 4 ? clamp(ATTENUATION, 0.0, 1.0) : map_visibility)));
        DIFFUSE_LIGHT = pow((vec3(value) + vec3(0.055)) / 1.055, vec3(2.4));
    } else {
    vec3 shaded_direct = direct * visibility;
    if (lightloom_meadow_shadows) {
        // Match meadow_palette_response's shade swatch in display RGB.
        // Interpolate only lighting in linear RGB; never blur the pixel art.
        // The ambient floor retains the authored crown/trunk self-shading.
        vec3 ratio = mix(CAST_SHADE,vec3(0.72,0.80,0.86),snow_weight);
        vec3 shade = max(base, palette_srgb_to_linear(lightloom_linear_to_srgb(colour) * ratio));
        shaded_direct = mix(shade - base, direct, visibility);
    }
    // Raking sun catches the outside of a crown. Use its existing fitted
    // normal and cast visibility, keeping the outline ink unlit.
    if (geographic_climate) {
        float edge = smoothstep(0.52,0.90,dot(weather_surface_normal,object_sun));
        float low = 1.0 - smoothstep(0.12,0.60,object_sun.y);
        float moon = world_twilight.w;
        vec3 bounce = mix(vec3(0.98,0.68,0.28),vec3(0.70,1.10,1.65),moon);
        float strength = mix(0.54 * low, 1.05, moon) + 0.18 * weather_rain;
        shaded_direct += bounce * edge * strength * visibility * max(0.0, colour.g - 0.07);
    }
    vec3 contribution = shaded_direct * LIGHT_COLOR / PI;
    DIFFUSE_LIGHT += contribution;
    }
    }
}
