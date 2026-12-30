// Jess's water styling over static depth-derived seabed tiles. The bank atlas
// protects raised faces and grass; animation never changes simulation data.
uniform bool water_effects = true;
uniform bool water_fast_paths = true;
uniform bool water_reflections = true;
uniform bool water_coverage_debug = false;
uniform bool water_wave_debug = false;
uniform bool water_coast_debug = false;
uniform bool water_bed_debug = false;
uniform float water_seed = 0.0;
uniform vec3 thermal_pool = vec3(0.0);
#include "res://core/rendering/weather_surface.gdshaderinc"
uniform sampler2D water_field : filter_linear, repeat_disable;
uniform sampler2D water_coast : filter_linear, repeat_disable;
uniform sampler2D water_noise : filter_linear, repeat_enable;

#include "res://core/rendering/water_patterns.gdshaderinc"
#include "res://core/rendering/water_seabed.gdshaderinc"
#include "res://core/rendering/water_ice.gdshaderinc"
#include "res://core/rendering/water_tide.gdshaderinc"

vec2 water_field_uv(vec2 local_point) {
	return ((floor(local_point * 2.0) + vec2(0.5)) / 16.0 + vec2(1.0)) / 34.0;
}

float water_clock() {
	return environmental_animation ? mod(animation_time < 0.0 ? TIME : animation_time, 240.0) : 0.0;
}

// A small bubble breaks, then a broken ring widens and dies. Fixed native
// pixel centres keep each arc in the same place through pan and zoom.
float vent_ring(vec2 delta, float phase) {
	vec2 pixel = delta * vec2(1.0, 1.8);
	float distance_px = length(pixel);
	float wave = abs(distance_px - 1.0 - 13.0 * phase);
	float arc = smoothstep(0.25,0.8,abs(pixel.y) / max(distance_px,1.0));
	return (1.0-smoothstep(0.4,1.2,wave)) * arc * (1.0-smoothstep(0.05,0.54,phase));
}

// Each intake makes two short wakes in the first wet cell. Use the
// categorical texel, never the direction interpolated across a bank.
float intake_wake(vec2 field_uv, float t) {
	vec2 cell = field_uv * 34.0;
	int code = int(round(texelFetch(water_field, ivec2(cell), 0).a * 255.0));
	if (code == 0) { return 0.0; }
	vec2 p = (fract(cell) - 0.5) * 16.0;
	// Left, up, right, down from the gate.
	if ((code & 1) == 0) { p = p.yx; }
	p.x *= code <= 2 ? -1.0 : 1.0;
	float travel = p.x + p.y * p.y * 0.115;
	float phase = fract(t * (137.0/240.0) - travel / 10.0);
	float foam = 1.0 - smoothstep(0.03, 0.11, abs(phase - 0.5));
	float edge = 1.0 - smoothstep(2.0, 4.5, abs(p.y + step(0.0,p.x) - 0.5));
	return foam * edge * (1.0 - smoothstep(0.5,7.5,p.x));
}

vec3 water_surface(vec2 point, vec2 field_uv, vec2 shore_bend, vec3 ground, float receiver, float sand, float rim_depth, float spring, vec3 toward_sun,
		out vec4 water_light, out float reflection_amount, out float water_coverage) {
	vec4 field = texture(water_field, field_uv);
	float pond = spring > 0.0 ? 1.0 : step(0.5, field.b);
	float shore = (field.g - 0.5) * 224.0;
	// At this distance every shifted dual-grid corner is wholly wet or dry.
	// Coast normals cannot change the constant authored tile. Debug still
	// reads its original data, and all near-shore optics retain the old path.
	vec4 coast = vec4(0.5,0.5,0.0,0.0);
	if (!water_fast_paths || abs(shore) <= 24.0 || water_coast_debug) {
		coast = texture(water_coast, field_uv);
	}
	float t = water_clock();
	float depth = field.r * field.r * 128.0;
	bool water_debug = water_coverage_debug || water_wave_debug || water_coast_debug || water_bed_debug;
	float ice = 0.0;
	float ice_edge = -8.0;
	if (!water_debug && ((weather_ice > 0.00001 && depth < 12.0) || (geographic_climate && climate_sea_ice > 0.00001))) {
		ice_edge = water_ice_grid(water_field,field_uv,point+vec2(0.25),8.0,false);
		ice = step(0.0,ice_edge);
	}
	vec2 seed = vec2(mod(water_seed, 251.0), mod(floor(water_seed / 251.0), 241.0)) / 256.0;
	float low = step(0.5, receiver);
	float beach = max(sand, step(2.5, receiver));
	// Place Jess's shore drawings over the beach lip. Their transparent margin
	// otherwise retreats entirely inside the water cell and never wets sand.
	float beach_margin = max(beach, step(0.08, coast.a)) * (1.0 - pond);
	vec2 shore_offset = shore_bend + round((coast.rg * 2.0 - 1.0) * 3.0) * (0.5 * beach_margin);
	// An incoming swell travels along a bay. Its phase is continuous at
	// chunk boundaries and shared by the wet lip, foam and exposed bank.
	float coast_time = 0.0;
	if (ice < 0.5 && pond < 0.5 && abs(shore) <= 24.0) {
		float along = TAU * dot(point / 65536.0, vec2(139.0, 85.0));
		coast_time = t + 0.56 * sin(along + seed.x * TAU);
	}
	vec4 shore_tile = water_shore_tile(point + shore_offset, field_uv + shore_offset / 272.0, coast_time, pond, shore);
	float lap = floor((0.5 + 0.5 * sin(TAU * coast_time / 2.5)) * 3.0 + 0.5) * 0.5 * (1.0 - pond) * (1.0 - ice);
	// The rounded lip can lie on the wet side of the cell distance
	// field at a headland. Follow the painted low bank's own steps.
	// At high water the wash reaches three quarters of the way up.
	float coverage = shore_tile.g;
	if (low > 0.5 && beach < 0.5) {
		shore = -2.0 * rim_depth;
		coverage = step(0.0, shore + lap);
	}
	// A seep has its own sub-cell contour but shares the pond's substrate,
	// reflections, rain and wave clock, including where the two meet.
	if (spring > 0.0) {
		shore = max(shore,spring);
		depth = min(1.8,spring * 0.45);
		coverage = 1.0;
		shore_tile.r = 0.0;
	}
	water_coverage = step(0.5,coverage);
	float wet = max(coverage, shore_tile.b * 0.85);
	if (low > 0.5 && beach < 0.5) { wet = step(-1.5, shore); }
	water_light = vec4(0.0);
	reflection_amount = 0.0;
	if (water_coverage_debug) { return vec3(coverage, step(0.2, wet) * low, low); }
	if (water_coast_debug) { return vec3(0.0, coast.a, pond); }
	// Final shoreline ownership is already known. An opaque snow-covered
	// ice pixel needs neither submerged substrate nor clear-ice decoration.
	if (ice > 0.5 && water_coverage > 0.5 && weather_snow_cover >= 0.18) {
		float snow;
		return water_ice_paint(vec3(0.0),point,ice_edge,1.0,toward_sun.xz,snow);
	}

	vec2 grain = (floor(point * 2.0) + vec2(0.5) + floor(seed * 256.0) * vec2(37.0, 71.0)) / 256.0;
	vec3 dry_sand = texelFetch(terrain_patterns, ivec2(floor(fract(grain) * 256.0)) + ivec2(0, 400), 0).rgb;
	float sand_material = max(sand, step(2.5, receiver));
	vec3 dry = mix(ground, dry_sand, sand_material);
	vec3 wet_tint = receiver > 1.5 && receiver < 2.5 ? vec3(0.69, 0.74, 0.77) : vec3(0.80, 0.85, 0.79);
	wet_tint = mix(wet_tint, vec3(0.766, 0.806, 0.863), sand_material);
	vec4 bed_tile = spring > 0.0 ? vec4(0.5,0.0,0.0,0.0) : water_bed_tile(point,field_uv);
	float bed = round(bed_tile.r * 2.0);
	if (water_bed_debug) { return vec3(1.0 - step(0.5, bed), step(0.5, bed) * (1.0 - step(1.5, bed)), step(1.5, bed)); }
	if (coverage < 0.5) {
		if (water_wave_debug) { return vec3(0.0); }
		if (low < 0.5) { return water_bed_color(bed, dry_sand, pond); }
		return mix(dry, dry * wet_tint, floor(wet * 4.0) / 4.0);
	}
	float sheet_depth = 0.30;
	float sheet = (1.0 - smoothstep(0.0, 4.0, max(0.0, shore)))
		* (1.0 - smoothstep(4.0, 12.0, depth)) * (1.0 - pond);
	float bank_receiver = low * (1.0 - step(0.0, shore));
	vec3 color = water_bed_paint(bed, dry_sand, pond, depth, sheet, sheet_depth, dry * wet_tint, bank_receiver);
	if (bed_tile.a > 0.0) {
		// Two painted transition tones join rounded categorical bed tiles.
		vec3 neighbour = water_bed_paint(round(bed_tile.b * 2.0), dry_sand, pond, depth, sheet, sheet_depth, dry * wet_tint, bank_receiver);
		color = mix(color, neighbour, bed_tile.a);
	}
	if (ice > 0.5) {
		float snow;
		color = water_ice_paint(color,point,ice_edge,1.0,toward_sun.xz,snow);
		reflection_amount = mix(0.055,0.075,pond) * (1.0 - snow);
		return color;
	}
	if (thermal_pool.z > 0.5 && pond > 0.5 && spring == 0.0 && !water_debug) {
		vec2 d = (field_uv * 34.0 - 1.0 - thermal_pool.xy) * 16.0;
		float pool = 1.0 - smoothstep(73.0, 95.0, length(d));
		// Aurora turquoise over the deep bowl, pale mineral shelf at its edge.
		vec3 dye = mix(vec3(171.,227.,197.), vec3(63.,191.,191.), smoothstep(1.0, 6.0, shore)) / 255.0;
		color = mix(color, dye, pool * 0.54);
		if (water_detail > 0.0) {
			float ring = vent_ring(d - vec2(17.,-9.), fract(t * (103.0/240.0) + 0.06));
			ring += vent_ring(d + vec2(22.,12.), fract(t * (79.0/240.0) + 0.61));
			color = mix(color, vec3(199.,241.,241.) / 255.0, ring * 0.74 * water_detail);
		}
	}
	if (field.a > 0.0 && water_detail > 0.0 && weather_ice < 0.30 && !water_debug) {
		float ripple = intake_wake(field_uv, t) * (1.0 - smoothstep(0.08, 0.30, weather_ice));
		color = mix(color, vec3(199.,241.,241.) / 255.0, 0.61 * water_detail * ripple);
	}
	if (pond > 0.5 && shore < 5.0) {
		// Still water catches the narrow shadow at the foot of a bank.
		vec2 outward = coast.rg * 2.0 - 1.0;
		float contact = shore + dot(outward, shore_bend);
		float reach = 1.65 - 1.1 * dot(outward, toward_sun.xz);
		float shade = step(contact, reach) * 0.35 + (1.0 - smoothstep(0.0, reach + 1.0, contact)) * 0.65;
		color *= vec3(1.0) - vec3(0.27,0.19,0.15) * shade;
	}
	// The visible bed receives a cast shadow in clear shallows. Diffuse
	// skylight dominates as the bed disappears, even under a long shadow.
	water_light.a = water_coverage * (0.97 - 0.66 * exp2(-0.58 * depth));
	float foam;
	color = water_pattern_color(color, point, seed, t, pond, shore_tile.r, depth, coast_time, shore, toward_sun, water_light.rgb, foam);
	if (water_wave_debug) { return vec3(foam, shore_tile.r, coverage); }
	reflection_amount = mix(0.24, 0.36, pond) * (1.0 - foam);
	if (weather_rain <= 0.00001) { return color; }
	float ripple = rain_field_ripple(point,t,weather_rain).x * 0.32;
	water_light.rgb *= 1.0 - ripple;
	return mix(color,weather_light,ripple);
}
