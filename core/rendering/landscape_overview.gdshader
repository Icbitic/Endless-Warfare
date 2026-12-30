shader_type canvas_item;
render_mode unshaded;

#include "res://core/rendering/vegetation_wind.gdshaderinc"
#include "res://core/rendering/daylight_palette.gdshaderinc"
#include "res://core/rendering/temperate_ground_palette.gdshaderinc"
uniform sampler2D water_noise : filter_linear_mipmap, repeat_enable;
uniform bool water_fast_paths = true;
uniform bool water_effects = true;
uniform float water_seed = 0.0;
#include "res://core/rendering/weather_surface.gdshaderinc"
#include "res://core/rendering/water_patterns.gdshaderinc"
#include "res://core/rendering/water_ice.gdshaderinc"

uniform sampler2D fields : filter_linear, repeat_disable;
uniform sampler2D structures : filter_linear, repeat_disable;
uniform sampler2D architecture : filter_linear, repeat_disable;
uniform sampler2D roof_coverage : filter_linear, repeat_disable;
uniform vec4 architecture_uv = vec4(1.0,1.0,0.0,0.0);
uniform float roof_shadow_height = 10.4;
uniform sampler2D ground_pigments : filter_linear, repeat_disable;
uniform sampler2D ground_normals : filter_linear, repeat_disable;
uniform vec4 surface_uv = vec4(1.0,1.0,0.0,0.0);
uniform sampler2D native_surface : filter_linear, repeat_disable;
uniform sampler2D native_surface_mask : filter_linear, repeat_disable;
uniform bool island_ground_enabled = true;
uniform vec4 tree_grid = vec4(1.0, 1.0, 0.0, 0.0);
uniform sampler2D tree_lookup : filter_nearest, repeat_disable;
uniform sampler2D crown_summary : filter_nearest, repeat_disable;
uniform vec4 crown_summary_uv = vec4(1.0,1.0,0.0,0.0);
uniform float crown_summary_weight = 0.0;
uniform float distant_crown_contrast = 0.26;
uniform int crown_shadow_count = 0;
uniform float crown_shadow_heights_native[6];
uniform float crown_shadow_groups[256];
uniform sampler2D tree_colours : filter_nearest, repeat_disable;
uniform sampler2D tree_palette : filter_nearest, repeat_disable;
uniform float cell_pixels = 1.0;
uniform float map_span = 0.0;
uniform float layer_opacity = 1.0;
uniform bool exposed_border = false;
uniform vec3 sun_colour = vec3(1.0);
uniform float sun_energy = 1.0;
uniform float ambient_fill = 1.0;
uniform vec3 toward_sun = vec3(-0.45, 0.64, -0.62);
uniform float cell_stride = 1.0;
uniform float tree_scale = 1.0;
uniform int tree_native_stride = 40;
uniform float individual_trees = 1.0;
// Linear-light averages of the SAME currently lit tree keys and ambient ink.
uniform vec3 canopy_low = vec3(0.04,0.13,0.07);
uniform vec3 canopy_high = vec3(0.27,0.39,0.08);
uniform vec3 canopy_ambient_low = vec3(0.01,0.03,0.02);
uniform vec3 canopy_ambient_high = vec3(0.02,0.04,0.02);
uniform float canopy_high_fraction = 0.3;
uniform bool lighting_enabled = true;
uniform bool backdrop_only = false;
uniform float backdrop_depth = 32.0;
uniform vec2 backdrop_size_native = vec2(1.0);
uniform bool grass_shadow_fringe = true;
uniform vec2 field_phase_native = vec2(0.0);
uniform float meadow_seed = 0.0;

vec3 decode_colour(vec3 value) {
	return mix(value / 12.92, pow((value + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), value));
}

vec3 encode_colour(vec3 value) {
	return mix(value * 12.92, 1.055 * pow(max(value, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055,
		step(vec3(0.0031308), value));
}

// Crisp, filled regions with about one raster pixel of edge coverage. This
// avoids turning woodland and soil into translucent, airbrushed patches.
float region(float value, float threshold) {
	float edge = max(fwidth(value) * 0.65, 0.008);
	return smoothstep(threshold - edge, threshold + edge, value);
}

vec3 surface_radiance(vec3 pigment) {
	if (!lighting_enabled) { return pigment; }
	vec3 unit = decode_colour(pigment);
	vec3 fill = unit * SKY_FILL;
	float elevation = clamp(toward_sun.y / 0.6396883116, 0.0, 1.15);
	return encode_colour(sky_light(fill) * ambient_fill + (unit - fill) * sun_colour * sun_energy * ground_exposure(elevation, geographic_climate));
}

vec3 overlap_water(vec3 pigment, vec2 point, float depth, float pond) {
	float detail = smoothstep(2.8,4.0,cell_pixels);
	if (!water_effects || detail <= 0.0) { return pigment; }
	vec2 seed = vec2(mod(water_seed,251.0),mod(floor(water_seed/251.0),241.0))/256.0;
	float t = environmental_animation ? mod(animation_time < 0.0 ? TIME : animation_time,240.0) : 0.0;
	vec3 sun_glint;
	float foam;
	// Same world pixels, seed, clock and authored masks as native water. Only
	// distant detail fades; streamed chunk boundaries never select a pattern.
	return mix(pigment,water_pattern_color(pigment,point,seed,t,pond,0.0,depth,0.0,32.0,toward_sun,sun_glint,foam),detail);
}

#include "res://core/rendering/world_climate.gdshaderinc"

float crown_cast_at(vec2 uv, int group_index) {
	vec4 caster = texture(crown_summary, uv);
	int source = clamp(int(round(caster.b * 255.0)), 0, crown_shadow_groups.length() - 1);
	return float(caster.a > 0.5 && crown_shadow_groups[source] == float(group_index));
}

// The map stores addresses, so blend the ink they point to, never the
// addresses themselves. Uncovered samples let the meadow show through.
vec4 crown_ink(vec2 uv) {
	vec4 label = texture(crown_summary, uv);
	if (label.a < 0.5) { return vec4(0.0); }
	ivec3 source = ivec3(round(label.rgb * 255.0));
	ivec2 pixel = source.xy + ivec2(0, source.z * tree_native_stride);
	return vec4(texelFetch(tree_colours, pixel, 0).rgb, 1.0);
}

vec4 crown_paint(vec2 uv) {
	vec2 size = vec2(textureSize(crown_summary, 0));
	vec2 pixel = uv * size - 0.5;
	vec2 origin = (floor(pixel) + 0.5) / size;
	vec2 d = 1.0 / size;
	// Integrate only the footprint of one screen pixel. A magnified native
	// crown sample stays crisp except where the pixel crosses its edge.
	vec2 footprint = vec2(min(1.0, 2.0 / max(0.01, cell_stride * cell_pixels)));
	vec2 t = clamp((fract(pixel) - 0.5) / footprint + 0.5, vec2(0.0), vec2(1.0));
	return mix(mix(crown_ink(origin), crown_ink(origin + vec2(d.x, 0.0)), t.x),
		mix(crown_ink(origin + vec2(0.0, d.y)), crown_ink(origin + d), t.x), t.y);
}

// Translation of a large summary quad changes interpolation precision at
// cell and shadow boundaries. Project pixel centres from the map origin so
// the same island sample survives an integral pan across either triangle.
varying flat vec2 map_origin;
varying flat vec4 map_axes;

void vertex() {
	mat4 screen = CANVAS_MATRIX * MODEL_MATRIX;
	map_origin = screen[3].xy;
	mat2 local = inverse(mat2(screen[0].xy, screen[1].xy));
	map_axes = vec4(local[0] * TEXTURE_PIXEL_SIZE, local[1] * TEXTURE_PIXEL_SIZE);
}

void fragment() {
	vec2 map_uv = UV;
	if (TEXTURE_PIXEL_SIZE.x < 1.0) {
		map_uv = mat2(map_axes.xy, map_axes.zw) * (FRAGCOORD.xy - map_origin);
	}
	vec2 geographic_cell = geography_origin+map_uv*geography_size;
	if ((regional_chart || geographic_climate) && abs(geographic_cell.y) > WORLD_HALF_HEIGHT) {
		COLOR = vec4(chart_margin(geographic_cell),1.0);
	} else if (regional_chart) {
		vec2 chart_uv = map_uv;
		if (wrapped_band) {
			vec2 globe = geographic_cell / vec2(WORLD_CIRCUMFERENCE,2.0*WORLD_HALF_HEIGHT) + 0.5;
			globe.x = fract(globe.x);
			vec2 size = vec2(textureSize(fields,0));
			chart_uv = (globe*(size-2.0)+1.0)/size;
		}
		COLOR = vec4(world_map_climate(geographic_cell,texture(fields,chart_uv),vec3(0.0),vec2(0.0),chart_uv),1.0);
	} else if (backdrop_only) {
		// Padding follows the same water palette and live light as map pixels;
		// extending an overview must not reveal an unlit rectangular sea band.
		vec2 point = mod(field_phase_native + map_uv * backdrop_size_native,vec2(65536.0));
		vec3 water = overlap_water(sea_pigment(backdrop_depth),point,backdrop_depth,0.0);
		if (water_effects && geographic_climate && climate_sea_ice > 0.00001) {
			float edge = water_ice_open_sea_grid(point);
			if (edge >= 0.0) {
				float snow;
				water = water_ice_paint(sea_pigment(backdrop_depth),point,edge,smoothstep(1.0,3.0,cell_pixels),toward_sun.xz,snow);
			}
		}
		COLOR = vec4(surface_radiance(water),1.0);
		if (geographic_climate) {
			float planetary = smoothstep(550.0,1420.0,map_span);
			if (planetary > 0.0) { COLOR.rgb = mix(COLOR.rgb,world_map_climate(geographic_cell,vec4(0.0),sea_pigment(backdrop_depth),point,map_uv),planetary); }
		}
	} else if (geographic_climate && map_span >= 1420.0) {
		// At full planetary weight all local lighting, water and canopy layers
		// would be replaced by the geographic lighting pass.
		vec4 field = texture(fields, map_uv);
		vec2 point = mod(field_phase_native + map_uv * vec2(textureSize(fields, 0)) * cell_stride * 8.0, vec2(65536.0));
		float depth = max(0.0, (0.5 - field.a) * 512.0);
		vec3 water = sea_pigment(depth);
		if (ocean_basins) {
			vec2 globe = geographic_cell / vec2(WORLD_CIRCUMFERENCE,2.0*WORLD_HALF_HEIGHT);
			water = chart_sea(globe,max(0.0,-texture(world_basin,map_uv).r),-180.0*globe.y);
		}
		COLOR = vec4(world_map_climate(geographic_cell,field,water,point,map_uv),1.0);
	} else {
	vec2 texel = 1.0 / vec2(textureSize(fields, 0));
	vec4 field = texture(fields, map_uv);
	vec2 local_surface = map_uv*surface_uv.xy+surface_uv.zw;
	vec4 surface_mask = texture(native_surface_mask,local_surface);
	float precise_architecture = textureSize(architecture,0).x > 1 ? smoothstep(0.5,0.9,cell_pixels) : 0.0;
	vec2 structure_uv = map_uv*architecture_uv.xy+architecture_uv.zw;
	vec4 masonry = texture(architecture,structure_uv) * precise_architecture;
	float native_blend = smoothstep(1.4,3.0,cell_pixels) * surface_mask.a;
	vec2 native_point = mod(field_phase_native + map_uv * vec2(textureSize(fields, 0)) * cell_stride * 8.0, vec2(65536.0));
	float land = step(0.5, field.a);
	land = mix(land,1.0-surface_mask.r/max(surface_mask.a,0.001),native_blend);
	float depth = max(0.0, (0.5 - field.a) * 512.0);
	float pond = surface_mask.g * native_blend;
	// Only water pixels and the planetary chart can use the wave and ice layers.
	vec3 water = vec3(0.0);
	vec3 open_water = vec3(0.0);
	if (land < 1.0 || (geographic_climate && map_span > 550.0)) {
		vec3 water_ink = water_column_pigment(depth,pond,exp2(-depth * 0.11));
		water = overlap_water(water_ink,native_point,depth,pond);
		if (ocean_basins && map_span > 700.0) {
			vec2 globe = geographic_cell / vec2(WORLD_CIRCUMFERENCE,2.0*WORLD_HALF_HEIGHT);
			vec3 basin = chart_sea(globe,max(0.0,-texture(world_basin,map_uv).r),-180.0*globe.y);
			water = mix(water,basin,smoothstep(700.0,1420.0,map_span));
		}
		// The planetary layer computes ice from climate. Feed it the open sea,
		// just as the sea backdrop does, so ice is applied once during the blend.
		open_water = water;
		if (water_effects && ((weather_ice > 0.00001 && depth < 12.0) || (geographic_climate && climate_sea_ice > 0.00001))) {
			float ice_edge = water_ice_grid(fields,map_uv,native_point,cell_stride*8.0,true);
			if (ice_edge >= 0.0) {
				float snow;
				water = water_ice_paint(water_ink,native_point,ice_edge,smoothstep(1.0,3.0,cell_pixels),toward_sun.xz,snow);
			}
		}
	}
	// Resolve exposure first. A continuous blanket or open water hides the
	// entire habitat palette. Partial cover still mixes both paintings.
	float terrain_land = land;
	land = land*(1.0-masonry.a)+masonry.a;
	vec4 snow_surface = vec4(0.0);
	if (weather_snow_cover > 0.00001 && land > 0.0) {
		float exposure = 1.0 - mix(texture(structures,map_uv).a,texture(roof_coverage,structure_uv).r,precise_architecture);
		snow_surface = weather_ground_snow(native_point,vec3(exposure,0.0,0.0),toward_sun.xz);
	}
	float ground_snow = snow_surface.a * land;
	float soil = region(field.g,0.32);
	float sand = region(field.b,0.25);
	vec3 meadow = MEADOW_DAY;
	vec3 ground = vec3(0.0);
	float relief = 1.0;
	vec4 ground_field = vec4(0.0);
	vec4 normal_field = vec4(0.0);
	if (land > 0.0 && island_ground_enabled) {
		vec2 ground_uv = cell_stride <= 2.0 ? (floor(map_uv / texel) + 0.5) * texel : map_uv;
		ground_field = texture(ground_pigments,ground_uv);
		normal_field = texture(ground_normals,ground_uv);
		if (lighting_enabled && ground_field.a > 0.1) {
			vec3 normal = normalize(normal_field.rgb / ground_field.a * 2.0 - 1.0);
			float facing = dot(normal,toward_sun) - toward_sun.y;
			relief += (facing < 0.0 ? -0.07 : 0.045) * smoothstep(0.01,0.14,abs(facing));
		}
	}
	if (land > 0.0 && ground_snow < 1.0) {
		if (geographic_climate) { meadow = regional_meadow(geographic_cell); }
		vec3 dye = meadow_shift(world_season.z,world_season.w);
		ground = mix(meadow+dye,vec3(0.43,0.36,0.26),soil);
		if (ground_field.a > 0.1) {
			// Both colour and seasonal response are coverage-weighted. Keep the
			// surveyed pigment through all six levels, including stone and rushes.
			ground = (ground_field.rgb + dye * (1.12 * normal_field.a)) * (relief / ground_field.a);
		}
		ground = mix(ground,DRY_SAND_DAY,sand);
		// Do not overwrite the habitat paint with the flat stencil meadow.
		float native_weight = native_blend*(1.0-surface_mask.b*float(island_ground_enabled));
		ground = mix(ground,texture(native_surface,local_surface).rgb/max(surface_mask.a,0.001),native_weight);
		if (masonry.a > 0.0) {
			ground = (ground*terrain_land*(1.0-masonry.a)+masonry.rgb)/max(land,0.0001);
		}
	}
	if (ground_snow > 0.0) {
		ground = mix(ground,snow_surface.rgb,ground_snow);
		float packed = climate_snow_drift * float(geographic_climate);
		ground *= mix(1.0,relief,ground_snow * (1.0 - 0.70 * packed));
	}
	// Planting is sampled on logical world cells, never screen coordinates.
	// Keep the same clearings while giving the stand a stepped pixel contour.
	vec2 forest_uv = (floor(map_uv * vec2(textureSize(fields,0)) * cell_stride) + vec2(0.5))
		/ (vec2(textureSize(fields,0)) * cell_stride);
	float density = texture(fields,forest_uv).r;
	float broad = density * 0.4;
	broad += (texture(fields, forest_uv + vec2(texel.x, 0.0)).r + texture(fields, forest_uv - vec2(texel.x, 0.0)).r
		+ texture(fields, forest_uv + vec2(0.0, texel.y)).r + texture(fields, forest_uv - vec2(0.0, texel.y)).r) * 0.15;
	density = mix(broad, density, smoothstep(0.3, 1.8, cell_pixels));
	float threshold = mix(0.055, 0.13, smoothstep(0.2, 1.6, cell_pixels));
	// Keep readable island-scale groups close to the planted crowns instead
	// of expanding the coarse density fringe into a large green platform.
	threshold = mix(threshold,0.22,smoothstep(2.2,3.8,cell_pixels));
	// A stand is partial cover. Keep habitat colour and clearings visible
	// through gaps even at the level where individual stamps no longer fit.
	float stand = (0.22 * region(density, threshold) + 0.46 * density) * land;
	// Switch to a coherent stand before individual trees become ghost dots.
	float individual = individual_trees;
	float forest = stand * (1.0 - individual);
	float crown_mix = 0.0;
	if (textureSize(crown_summary,0).x > 1) {
		crown_mix = crown_summary_weight*(1.0-individual);
		forest *= 1.0-crown_mix;
	}
	// Sunlit fringes frame the cooler interior of each connected stand.
	float canopy_band = clamp(canopy_high_fraction - 0.08
		- 0.23 * smoothstep(threshold, threshold + 0.5, broad), 0.0, 1.0);
	vec3 canopy = mix(canopy_low, canopy_high, canopy_band);
	vec3 canopy_fill = mix(canopy_ambient_low, canopy_ambient_high, canopy_band);
	if (lighting_enabled) {
		// A continuous application of the individual tree tint creates a
		// periodic grid across a large stand. Use the mean seasonal colour.
		vec3 tint = grove_tint(canopy, 0.5);
		canopy = (sky_light(canopy_fill) * ambient_fill + max(canopy - canopy_fill,vec3(0.0)) * sun_colour * sun_energy) * tint;
	}
	canopy = encode_colour(canopy);
	if (weather_snow_cover > 0.00001) {
		float snow = weather_snow_mask(0.85,1.0);
		canopy = mix(canopy,surface_radiance(weather_snow_ink(0.85)),snow);
	}

	vec2 slope = toward_sun.xz / vec2(1.0, 1.2207745888) / max(toward_sun.y, 0.18);
	vec2 cast_offset = clamp(slope, vec2(-12.0), vec2(12.0)) * (3.0 * tree_scale / cell_stride) * texel;
	float cast_density = texture(fields, map_uv + cast_offset).r;
	float shade = min(0.65, cast_density) * land;
	vec2 grass_tip_offset = vec2(0.0);
	float grass_cover = 0.0;
	if (grass_shadow_fringe && cell_pixels > 0.55 && ground_snow < 1.0 && masonry.a < 1.0) {
		// A height-aware edge-coverage proxy takes over from the native raised
		// receivers. It samples the SAME stand shadow at blade-tip height.
		// Only differing base/tip visibility can alter the ground colour.
		vec2 point = native_point;
		float patch = textureLod(vegetation_noise, point / 256.0, 0.0).r;
		float height = 0.22 + patch * 0.48;
		grass_tip_offset = (vec2(0.0, height * 0.573576436) - slope * height) / cell_stride * texel;
		grass_cover = smoothstep(0.38, 0.65, patch) * 0.75 * smoothstep(0.55, 1.7, cell_pixels)
			* (1.0 - ground_snow) * (1.0 - masonry.a);
		if (crown_mix < 1.0) {
			float tip_shade = min(0.65, texture(fields, map_uv + cast_offset + grass_tip_offset).r) * land;
			shade = mix(shade, tip_shade, grass_cover);
		}
	}
	if (crown_mix > 0.0 && land > 0.0 && forest < 1.0) {
		// Source crowns already include their camera-height projection. Undo
		// it for each source-derived height group before casting along the sun.
		// Stable source groups avoid shadows shifting when a pan changes roots.
		float crown_shade = 0.0;
		float tip_shade = 0.0;
		for (int shadow_group = 0; shadow_group < 6; shadow_group++) {
			if (shadow_group >= crown_shadow_count) { break; }
			float height = crown_shadow_heights_native[shadow_group]*tree_scale/8.0;
			vec2 crown_cast = (clamp(slope,vec2(-12.0),vec2(12.0))-vec2(0.0,0.573576436))*height/cell_stride*texel;
			vec2 caster_uv = (map_uv + crown_cast) * crown_summary_uv.xy + crown_summary_uv.zw;
			crown_shade = max(crown_shade, crown_cast_at(caster_uv, shadow_group));
			if (grass_cover > 0.0) {
				tip_shade = max(tip_shade, crown_cast_at(caster_uv + grass_tip_offset * crown_summary_uv.xy, shadow_group));
			}
			if (crown_shade > 0.5 && (grass_cover <= 0.0 || tip_shade > 0.5)) { break; }
		}
		crown_shade = mix(crown_shade, tip_shade, grass_cover) * land;
		shade = mix(shade,crown_shade,crown_mix);
	}
	shade *= (1.0 - forest) * (1.0-individual*0.5) * step(0.0, toward_sun.y);
	vec3 shadow_tint = mix(cast_pigment(toward_sun.y / 0.6396883116, 1.0 - forest), vec3(0.72,0.79,0.85),ground_snow);
	ground = mix(ground, ground * shadow_tint, shade);

	// A narrow, muted coastal lip keeps the land shape legible. It follows
	// the real land/water mask, rather than expanding or redrawing the coast.
	float neighbour = min(min(texture(fields, map_uv + vec2(texel.x * 0.65, 0.0)).a, texture(fields, map_uv - vec2(texel.x * 0.65, 0.0)).a),
		min(texture(fields, map_uv + vec2(0.0, texel.y * 0.65)).a, texture(fields, map_uv - vec2(0.0, texel.y * 0.65)).a));
	float coast = land * (1.0 - step(0.5, neighbour));
	ground = mix(ground, vec3(0.66, 0.68, 0.43), coast * 0.65 * (1.0-native_blend)*(1.0-masonry.a));
	vec3 pigment = mix(water, ground, land);
	vec3 footprint = texture(structures, map_uv).rgb * (1.0-native_blend)*(1.0-precise_architecture);
	// Preserve the earlier architectural footprint treatment.
	pigment = mix(pigment, vec3(0.68, 0.62, 0.40), smoothstep(0.03, 0.55, footprint.b));
	pigment = mix(pigment, vec3(0.61, 0.60, 0.55), smoothstep(0.12, 0.70, footprint.g));
	pigment = mix(pigment, vec3(0.18, 0.20, 0.21), smoothstep(0.04, 0.50, footprint.r));
	// Roofs have no visible surface in either renderer. Distant views retain
	// their projected shadow coverage, including partial rafter silhouettes.
	vec2 roof_offset = toward_sun.xz / vec2(1.0,1.2207745888) / max(toward_sun.y,0.10)
		* roof_shadow_height / (cell_stride*8.0) * texel;
	float roof_shade = mix(texture(structures,map_uv+roof_offset).a,
		texture(roof_coverage,(map_uv+roof_offset)*architecture_uv.xy+architecture_uv.zw).r,
		precise_architecture)*step(0.0,toward_sun.y);
	pigment *= mix(vec3(1.0),shadow_tint,clamp(roof_shade,0.0,1.0));
	vec3 surface = surface_radiance(pigment);
	if (precise_architecture > 0.0 && lighting_enabled && world_twilight.w > 0.0) {
		float room = texture(roof_coverage,structure_uv).g * precise_architecture;
		if (room > 0.0) {
			float dusk = world_twilight.w;
			vec3 sky = decode_colour(surface) * (vec3(1.0) - vec3(0.18,0.32,0.66) * (dusk * smoothstep(0.0,0.20,room)));
			vec3 hearth = decode_colour(pigment) * 2.63 + vec3(0.22) * smoothstep(0.57,0.89,room);
			surface = encode_colour(sky + hearth * vec3(1.0,0.54,0.228) * room * dusk);
		}
	}
	pigment = mix(surface,canopy,forest);
	if (ocean_basins && cell_pixels < 0.45 && land > 0.0) {
		// Retain warm sand and breaks in the forest at archipelago scale.
		float height = clamp((field.a-0.5)*2.0,0.0,1.0);
		float woods = smoothstep(0.06,0.38,density);
		meadow += meadow_shift(world_season.z,world_season.w);
		vec3 islands = mix(meadow*1.13,meadow*vec3(0.58,0.77,0.72),woods);
		islands = mix(islands,DRY_SAND_DAY,0.82*(1.0-smoothstep(0.0,0.16,height)));
		pigment = mix(pigment,surface_radiance(islands),0.78*(1.0-ground_snow)*(1.0-smoothstep(0.12,0.45,cell_pixels)));
	}
	vec2 pixel = floor(map_uv * tree_grid.xy) - tree_grid.zw;
	ivec2 coord = clamp(ivec2(pixel), ivec2(0), textureSize(tree_lookup, 0) - 1);
	ivec2 ink = ivec2(round(texelFetch(tree_lookup, coord, 0).rg * 255.0));
	if ((ink.x | ink.y) != 0 && individual > 0.0) {
		vec3 colour = texelFetch(tree_palette, ink, 0).rgb;
		vec3 base = texelFetch(tree_palette, ink + ivec2(256,0), 0).rgb;
		float snow = 0.0;
		if (weather_snow_cover > 0.00001) {
			// Preserve the original lookup silhouette; bright upward parts carry
			// more snow when individual original sprites still read at this scale.
			float facing = smoothstep(0.18,0.48,dot(colour,vec3(0.21,0.72,0.07)));
			snow = weather_snow_mask(facing,1.0);
			colour = mix(colour,weather_snow_tone(colour,facing),snow);
			base = mix(base,encode_colour(decode_colour(weather_snow_ink(facing))*SKY_FILL),snow);
		}
		if (lighting_enabled) {
			vec3 ambient = decode_colour(base);
			colour = encode_colour(sky_light(ambient) * ambient_fill + max(decode_colour(colour) - ambient, vec3(0.0)) * sun_colour * sun_energy);
		}
		pigment = mix(pigment, colour, individual);
	}
	vec4 crown = vec4(0.0);
	if (crown_mix > 0.0) { crown = crown_paint(map_uv * crown_summary_uv.xy + crown_summary_uv.zw); }
	if (crown.a > 0.0) {
		vec3 colour = crown.rgb / crown.a;
		vec3 base = encode_colour(decode_colour(colour) * SKY_FILL);
		float snow = 0.0;
		if (weather_snow_cover > 0.00001) {
			float facing = smoothstep(0.18,0.48,dot(colour,vec3(0.21,0.72,0.07)));
			snow = weather_snow_mask(facing,1.0);
			colour = mix(colour,weather_snow_tone(colour,facing),snow);
			base = mix(base,encode_colour(decode_colour(weather_snow_ink(facing))*SKY_FILL),snow);
		}
		if (lighting_enabled) {
			vec3 ambient = decode_colour(base);
			colour = encode_colour(sky_light(ambient)*ambient_fill+max(decode_colour(colour)-ambient,vec3(0.0))*sun_colour*sun_energy);
		}
		// Subpixel foliage aggregates toward its live regional pigment. Keep
		// connected source highlights without the sparkle of full-contrast ink.
		float ink_contrast = mix(distant_crown_contrast, 0.48, smoothstep(5.0, 9.0, cell_pixels));
		colour = encode_colour(mix(decode_colour(canopy),decode_colour(colour),ink_contrast));
		pigment = mix(pigment,colour,crown_mix * crown.a);
	}
	COLOR = vec4(pigment, 1.0);
	if (geographic_climate) {
		float planetary = smoothstep(550.0,1420.0,map_span);
		if (planetary > 0.0) { COLOR.rgb = mix(COLOR.rgb,world_map_climate(geographic_cell,field,open_water,native_point,map_uv),planetary); }
	}
	}
	// A fast zoom can outrun even the outermost downloaded samples.
	// Soften only the exposed survey boundary over the resident atlas.
	if (exposed_border) {
		vec2 edge = min(map_uv,1.0-map_uv)*vec2(textureSize(fields,0));
		COLOR.a *= smoothstep(0.0,32.0,min(edge.x,edge.y)*cell_stride*cell_pixels);
	}
	COLOR.a *= layer_opacity;
}
