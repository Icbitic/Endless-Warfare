// Cosmetic ice grows on the same eight-pixel half-cell grid as land and snow.
float water_ice_pack_field(vec2 point) {
	// Every wavelength divides the renderer's 65536-native-pixel phase.
	// The former 24-cell field did not close at a floating-origin wrap.
	vec2 pixel = mod(point,vec2(65536.0));
	vec2 drift = vec2(weather_field(pixel/512.0+vec2(17.0,53.0),128.0),
		weather_field(pixel/512.0+vec2(73.0,29.0),128.0))-vec2(0.5);
	vec2 growth = pixel+drift*128.0;
	// A gently displaced broad sheet with secondary lobes avoids repeated
	// axis-aligned oval holes. It still classifies shared eight-pixel nodes.
	float field = weather_field(growth/256.0+vec2(39.0,71.0),256.0)*0.78
		+weather_field(growth/128.0+vec2(61.0,13.0),512.0)*0.22;
	// Combining scales reduces variation; retain open leads at partial cover.
	return clamp((field-0.5)*1.2+0.5,0.0,1.0);
}

float water_ice_pack_node(vec2 point) {
	if (!geographic_climate || climate_sea_ice < 0.18) { return 0.0; }
	if (climate_sea_ice >= 0.91) { return 1.0; }
	return step(0.18+water_ice_pack_field(point)*0.73,climate_sea_ice);
}

float water_ice_margin(vec2 point, float depth) {
	vec2 pixel = mod(point,vec2(65536.0));
	vec2 drift = vec2(weather_field(pixel / 128.0 + vec2(19.0,67.0),512.0),
		weather_field(pixel / 128.0 + vec2(71.0,31.0),512.0)) - vec2(0.5);
	vec2 growth = pixel + drift * 24.0;
	float basin = weather_field(growth / 64.0 + vec2(13.0,79.0),1024.0) * 0.72
		+ weather_field(growth / 32.0 + vec2(29.0),2048.0) * 0.28;
	float threshold = 0.14 + basin * 0.44 + smoothstep(0.5,11.0,depth) * 0.67;
	return weather_ice - threshold;
}

// Signed native-pixel distance for the sixteen connected corner cases.
// Neighbouring cells share frozen nodes; only exposed corners are rounded.
// Full interiors have no tile lines, cracks or repeated inset borders.
float water_ice_corner_distance(vec2 point, vec4 frozen) {
	int mask = int(dot(frozen,vec4(1.0,2.0,4.0,8.0)));
	if (mask == 0) { return -8.0; }
	if (mask == 15) { return 8.0; }
	if (mask == 3) { return (0.5-point.y)*8.0; }
	if (mask == 12) { return (point.y-0.5)*8.0; }
	if (mask == 5) { return (0.5-point.x)*8.0; }
	if (mask == 10) { return (point.x-0.5)*8.0; }
	if (mask == 6) {
		return (0.5-min(distance(point,vec2(1.0,0.0)),distance(point,vec2(0.0,1.0))))*8.0;
	}
	if (mask == 9) {
		return (0.5-min(length(point),distance(point,vec2(1.0))))*8.0;
	}
	float count = dot(frozen,vec4(1.0));
	vec2 corner = vec2(frozen.y+frozen.w,frozen.z+frozen.w);
	if (count < 2.0) { return (0.5-distance(point,corner))*8.0; }
	return (distance(point,vec2(2.0)-corner)-0.5)*8.0;
}

// A whole eight-unit patch has one answer if the centre is far enough
// from the moving edge. Cubic interpolation has slope <= 1.5. From the
// centre to a corner each drift component changes by <= 8*1.5*128/512 = 3
// units. The warped corner is at most 14 units away in Manhattan distance,
// so the threshold changes by <= 14*1.5*(.78/256+.22/128)*1.2*.73 < .09.
// Return zero for the uncertain band, which still needs all four nodes.
const float ICE_PACK_BOUND = 0.09;

float water_ice_pack_span(vec2 anchor) {
	if (!geographic_climate || climate_sea_ice < 0.18) { return -8.0; }
	if (climate_sea_ice >= 0.91) { return 8.0; }
	float delta = climate_sea_ice - (0.18 + 0.73*water_ice_pack_field(anchor+vec2(4.0)));
	return abs(delta) > ICE_PACK_BOUND ? sign(delta)*8.0 : 0.0;
}

float water_ice_open_sea_grid(vec2 point) {
	vec2 pixel = weather_texel_centre(point);
	vec2 anchor = floor((pixel-vec2(4.0))/8.0)*8.0+vec2(4.0);
	float pack = water_ice_pack_span(anchor);
	if (pack != 0.0) { return pack; }
	vec4 frozen = vec4(water_ice_pack_node(anchor),water_ice_pack_node(anchor+vec2(8.0,0.0)),
		water_ice_pack_node(anchor+vec2(0.0,8.0)),water_ice_pack_node(anchor+vec2(8.0)));
	return water_ice_corner_distance((pixel-anchor)/8.0,frozen);
}

float water_frozen_at_depth(vec2 point, float depth) {
	if (geographic_climate && climate_sea_ice > 0.00001) {
		// Polar sea ice floats above deep water too. Sheltered/shallow water
		// freezes first; pack ice spreads across the open ocean in sustained cold.
		float pack = water_ice_pack_node(point);
		if (depth >= 12.0 || pack > 0.5) { return pack; }
	}
	if (depth >= 12.0) { return 0.0; }
	// Growth lies in [0,1]. Classify uniform shallow/deep nodes directly,
	// without evaluating their four world-noise fields or retaining a second
	// set of depth vectors in the calling surface shader.
	float base = smoothstep(0.5,11.0,depth)*0.67;
	if (weather_ice < 0.14+base-0.00001) { return 0.0; }
	if (weather_ice >= 0.58+base+0.00001) { return 1.0; }
	return step(0.0,water_ice_margin(point,depth));
}

float water_ice_depth(vec4 field, bool overview) {
	return overview ? max(0.0,(0.5-field.a)*512.0) : field.r*field.r*128.0;
}

float water_ice_grid(sampler2D field, vec2 uv, vec2 point, float texel_native, bool overview) {
	if (weather_ice <= 0.00001 && (!geographic_climate || climate_sea_ice <= 0.00001)) { return -8.0; }
	vec2 pixel = weather_texel_centre(point);
	// Same half-cell display grid as the terrain's connected corner masks.
	// Both renderers sample depths at world cell centres, never at the moving
	// contour. The four nodes fit the existing one-cell chunk halo.
	vec2 anchor = floor((pixel-vec2(4.0))/8.0)*8.0+vec2(4.0);
	vec2 scale = vec2(textureSize(field,0))*texel_native;
	vec2 origin = uv+(anchor-point)/scale;
	vec2 step_uv = vec2(8.0)/scale;
	float pack = water_ice_pack_span(anchor);
	if (pack > 0.0) { return pack; }
	vec4 depth = vec4(
		water_ice_depth(texture(field,origin),overview),
		water_ice_depth(texture(field,origin+vec2(step_uv.x,0.0)),overview),
		water_ice_depth(texture(field,origin+vec2(0.0,step_uv.y)),overview),
		water_ice_depth(texture(field,origin+step_uv),overview));
	// Shallows can freeze even with open sea around them.
	if (pack < 0.0 && all(greaterThanEqual(depth,vec4(12.0)))) { return pack; }
	vec4 frozen = vec4(
		water_frozen_at_depth(anchor,depth.x),
		water_frozen_at_depth(anchor+vec2(8.0,0.0),depth.y),
		water_frozen_at_depth(anchor+vec2(0.0,8.0),depth.z),
		water_frozen_at_depth(anchor+vec2(8.0),depth.w));
	return water_ice_corner_distance((pixel-anchor)/8.0,frozen);
}

vec3 water_ice_paint(vec3 water, vec2 point, float edge, float detail, vec2 toward_sun, out float snow) {
	vec2 pixel = weather_texel_centre(point);
	vec4 snow_surface = weather_snow_surface(pixel,vec3(1.0,0.0,0.0),toward_sun);
	snow = snow_surface.a;
	// The low, wind-exposed ice carries a bluer blanket than the bank above
	// it. Retain the land painting's drift shapes and the live sun response.
	float ice_showing = mix(0.38,0.24,smoothstep(0.45,1.0,weather_snow_cover));
	vec3 snow_ink = mix(snow_surface.rgb,vec3(0.58,0.74,0.80),ice_showing);
	// Opaque settled snow completely replaces clear-ice tones and frost.
	if (snow >= 1.0) { return snow_ink; }
	float cloud = weather_field(pixel / 64.0 + vec2(43.0),1024.0);
	float tone = floor(cloud * 4.0) / 3.0;
	vec3 ink = mix(vec3(0.53,0.69,0.75),vec3(0.65,0.78,0.81),tone);
	ink = mix(water,ink,0.90);
	// A subdued pale rim and occasional swept frost marks describe a thin
	// sheet. They stay still and have no tessellated plate or floor pattern.
	float rim = 1.0-step(0.5,edge);
	ink = mix(ink,vec3(0.70,0.81,0.83),rim * 0.32);
	vec2 brush = vec2(pixel.x + pixel.y * 0.5,pixel.y * 4.0);
	float stroke = step(0.78,weather_field(brush / 32.0 + vec2(83.0,41.0),1024.0));
	ink = mix(ink,vec3(0.73,0.82,0.83),stroke * detail * 0.25);
	// Land and frozen water share one logical snow grid at the shoreline.
	// Snow on lower frozen water receives a slightly cooler tint. Raised
	// authored bank faces remain exposed between this sheet and snowy land.
	return mix(ink,snow_ink,snow);
}
