// Weather samples the surface in world units. Native texels span half a world unit.
// No textures or authored palette entries are changed, and the dry path exits.
uniform float weather_rain = 0.0;
uniform float weather_snow = 0.0;
uniform float weather_snow_cover = 0.0;
uniform float weather_ice = 0.0;
uniform bool geographic_climate = false;
uniform float climate_sea_ice = 0.0;
uniform float climate_snow_drift = 0.0;
uniform vec3 weather_light = vec3(1.0);
#include "res://core/rendering/rain_field.gdshaderinc"

float weather_hash(vec2 point) {
	vec3 p = fract(vec3(point.xyx) * vec3(0.1031,0.1030,0.0973));
	p += dot(p,p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

vec3 weather_field_sample(vec2 point, float period) {
	vec2 cell = floor(point);
	vec2 weight = fract(point);
	vec2 derivative = 6.0 * weight * (1.0 - weight);
	weight = weight * weight * (3.0 - 2.0 * weight);
	float a = weather_hash(mod(cell,period));
	float b = weather_hash(mod(cell + vec2(1.0,0.0),period));
	float c = weather_hash(mod(cell + vec2(0.0,1.0),period));
	float d = weather_hash(mod(cell + vec2(1.0),period));
	return vec3(mix(mix(a,b,weight.x),mix(c,d,weight.x),weight.y),
		mix(b-a,d-c,weight.y) * derivative.x,mix(c-a,d-b,weight.x) * derivative.y);
}

float weather_field(vec2 point, float period) {
	return weather_field_sample(point,period).x;
}

// Pixel centres in the fixed world coordinate system (two art texels per world unit).
vec2 weather_texel_centre(vec2 point) {
	return floor(point * 2.0) * 0.5 + vec2(0.25);
}

float weather_snow_mask(float facing, float exposure) {
	if (weather_snow_cover <= 0.00001 || facing < 0.25 || exposure < 0.05) { return 0.0; }
	// Accumulation coats every exposed surface. Spatial variation describes
	// snow depth and pigment, never random holes through the settled blanket.
	float coat = smoothstep(0.005,0.18,weather_snow_cover);
	float support = smoothstep(0.35 - weather_snow_cover * 0.15,0.80 - weather_snow_cover * 0.10,facing);
	support = floor(support * 3.0 + 0.5) / 3.0;
	return coat * support * clamp(exposure,0.0,1.0);
}

vec3 weather_snow_ink(float facing) {
	return facing > 0.72 ? vec3(0.96,0.975,0.965) : vec3(0.74,0.84,0.90);
}

// Break up a snow line in clusters of a few native pixels. Leave deep
// shelter and exposed ground alone, and use the same contour on all floors.
float drift_margin(vec2 point, float exposure) {
	if (exposure <= 0.0 || exposure >= 1.0) { return exposure - 0.5; }
	vec2 pixel = weather_texel_centre(point);
	float shift = weather_field(pixel / 4.0 + vec2(59.0,61.0),16384.0);
	float lip = weather_field(pixel / 2.0 + vec2(58.0,25.0),32768.0);
	float edge = (shift - 0.5) * 0.40 + (lip - 0.5) * 0.19;
	return exposure - clamp(0.462 - edge,0.348,0.593);
}

float weather_snow_coverage(vec2 point, float exposure) {
	return weather_snow_mask(1.0,1.0) * step(0.0,drift_margin(point,exposure));
}

vec3 snow_drift_pigment(vec2 pixel, float depth, vec2 sun) {
	// Broad wind-packed shelves with narrower, broken ridges. The shear and
	// periods close exactly when the world-space pixel address wraps.
	vec2 drift_point = vec2(pixel.x + pixel.y * 0.5, pixel.y - pixel.x * 0.25) / vec2(128.0, 32.0);
	vec3 drift = weather_field_sample(drift_point + vec2(61.0, 19.0), 128.0);
	float packed = mix(drift.x, depth, 0.30);
	float steps = floor(smoothstep(0.14, 0.84, packed) * 6.0 + 0.5) / 6.0;
	vec3 ink = mix(vec3(0.835, 0.892, 0.930), vec3(0.965, 0.975, 0.970), steps);
	vec2 slope = vec2(drift.y - drift.z, drift.y * 0.5 + drift.z * 4.0);
	float facing = dot(slope / max(length(slope), 0.00001), sun);
	float crest = smoothstep(0.52, 0.59, packed) * (1.0 - smoothstep(0.60, 0.67, packed));
	ink = mix(ink, vec3(0.975, 0.985, 0.975), crest * smoothstep(0.02, 0.75, facing) * 0.28);
	return ink * (1.0 - max(0.0, -facing) * 0.026);
}

vec4 snow_surface_pigment(vec2 point, vec3 shelter, vec2 toward_sun, float wind_drift) {
	float exposure = shelter.x;
	float margin = drift_margin(point,exposure);
	float cover = weather_snow_mask(1.0,1.0) * step(0.0,margin);
	if (cover <= 0.00001) { return vec4(weather_snow_ink(1.0),0.0); }
	// Quiet stepped depth tones remain world anchored on the native pixel grid.
	// Roof shelter determines the boundary; depth variation never reveals dirt.
	vec2 pixel = weather_texel_centre(point);
	vec3 drift = weather_field_sample(pixel / 64.0 + vec2(31.0,67.0),1024.0);
	float tone = floor(min(drift.x,0.99999)*6.0)/5.0;
	// Closer depth tones avoid the broad blue-grey slabs of a posterized
	// blanket. Small paired wind marks add scale without exposing bare ground.
	vec3 ink = mix(vec3(0.89,0.925,0.945),vec3(0.97,0.98,0.965),tone);
	vec2 sun = normalize(toward_sun + vec2(0.00001));
	float unlit = max(0.0,-dot(drift.yz / max(length(drift.yz),0.00001),sun));
	ink *= 1.0 - unlit * 0.018;
	if (wind_drift > 0.001) { ink = mix(ink, snow_drift_pigment(pixel, drift.x, sun), wind_drift); }
	vec2 native_pixel = mod(floor(point * 2.0),vec2(16.0));
	float sweep_seed = weather_hash(mod(floor(point/8.0),vec2(8192.0))+vec2(79.0,37.0));
	vec2 start = vec2(3.0,4.0) + floor(fract(sweep_seed * vec2(67.0,109.0))*6.0);
	vec2 brush = native_pixel - start;
	float swept = step(0.91,sweep_seed)*float(brush.y == 0.0 && brush.x >= 0.0 && brush.x <= 3.0);
	float lip = step(0.91,sweep_seed)*float(brush.y == 1.0 && brush.x >= 1.0 && brush.x <= 2.0);
	ink = mix(ink,vec3(0.84,0.90,0.94),swept*0.42);
	ink = mix(ink,vec3(0.99,0.99,0.97),lip*0.50);
	// The slope of a drift catches light at its upper lip. A shorter
	// blue return faces the camera. The middle stays continuous with
	// exposed ground, even if the fallen roof crosses a floor boundary.
	if (margin < 0.36) {
		float side = -dot(shelter.yz,sun) * 0.48 + shelter.z * 0.72;
		if (margin < 0.063 - side * 0.026) {
			ink = side > 0.24 ? vec3(0.970,0.986,0.995) : vec3(0.690,0.777,0.855);
		} else if (margin < 0.136 - side * 0.046 && side < -0.18) {
			ink = mix(ink,vec3(0.792,0.855,0.921),0.79);
		} else if (side > 0.26 && margin < 0.19 + side * 0.15) {
			ink = mix(ink,vec3(0.998,0.997,0.988),0.85);
		}
	}
	return vec4(ink,cover);
}

vec4 weather_snow_surface(vec2 point, vec3 shelter, vec2 toward_sun) {
	return snow_surface_pigment(point, shelter, toward_sun, 0.0);
}

vec4 weather_ground_snow(vec2 point, vec3 shelter, vec2 toward_sun) {
	return snow_surface_pigment(point, shelter, toward_sun, geographic_climate ? climate_snow_drift : 0.0);
}

vec3 weather_snow_tone(vec3 original, float facing) {
	// Preserve the authored clusters and self-shading beneath the snow cap.
	// Four clean tones prevent a white cutout from flattening a crown or rock.
	float value = dot(original,vec3(0.21,0.72,0.07));
	float tone = floor(smoothstep(0.12,0.68,value) * 4.0 + 0.5) / 4.0;
	return mix(vec3(0.60,0.72,0.81),weather_snow_ink(facing),tone);
}

// The same snow blanket crosses tiny ground-hugging plants and loose stone.
// Upper rock faces and stems still carry the separate cap from their painting.
vec3 weather_prop_snow(vec3 paint, float facing, float height, vec2 point, vec2 sun,
		sampler2D art, ivec2 at, int row, int shelter_row) {
	if (shelter_row > 1) {
		// The roof slopes towards the camera. A drift reaches farther
		// down the slope as snow builds, stopping at the canopy's edge.
		if (row >= shelter_row) { return paint; }
		float cover = smoothstep(0.04, 0.84, weather_snow_cover);
		float pile = weather_field(vec2(floor(point.x * 2.0) * 0.25, float(shelter_row)), 256.0);
		float edge = mix(5.5, 0.75, cover) + round((pile - 0.5) * 4.5);
		float cap = smoothstep(edge, edge + 1.15, float(shelter_row - row));
		float ink = dot(paint, vec3(0.21, 0.72, 0.07));
		float top = mix(0.12, 1.0, smoothstep(0.12, 0.30, ink));
		vec3 frost = mix(weather_snow_tone(paint, facing), vec3(0.89, 0.93, 0.95), 0.54);
		return mix(paint, frost, cap * top * smoothstep(0.01, 0.42, weather_snow_cover));
	}

	// Let the drift rise past low leaves. A long translucent transition
	// leaves outlines floating on top of a fully covered field.
	float drift = 2.5 * smoothstep(0.12, 0.84, weather_snow_cover);
	// Groundcover sinks into a drift. Painting white over the base of
	// a bench would put bright snow on its feet inside their own shadow.
	float buried = shelter_row > 0 ? 0.0 : 1.0 - smoothstep(drift - 0.6, drift, height);
	// Only the light-facing planes hold a cap. Keep the ink and the dark
	// gaps between stems visible above the drift, even on flat painted props.
	float value = dot(paint, vec3(0.21, 0.72, 0.07));
	float coat = weather_snow_mask(facing, 1.0) * mix(0.22, 1.0, smoothstep(0.19, 0.49, value));
	// Snow slips off steep sides before it fills the ink between boards
	// or leaf clusters. Upward-facing ledges still collect a full cap.
	coat *= mix(0.24, 1.0, smoothstep(0.46, 0.89, facing));
	// A broad fitted normal can cover the lid, sides and legs of a stand.
	// Let the actual silhouette shelter its front. Test within this sprite
	// so the next painting in the atlas cannot change the snow line.
	float shelter = 0.0;
	if (row >= 3) { shelter += texelFetch(art, at - ivec2(0, 3), 0).a * 0.40; }
	if (row >= 5) { shelter += texelFetch(art, at - ivec2(0, 5), 0).a * 0.50; }
	coat *= 1.0 - shelter;
	vec3 exposed = mix(paint, weather_snow_tone(paint, facing), coat);
	if (buried > 0.001) {
		return mix(exposed, weather_ground_snow(point, vec3(1.0, 0.0, 0.0), sun).rgb, buried);
	}
	return exposed;
}

// Follow painted boughs across both parts of the lighting equation. The
// underside stays pine green, even if a broad receiver points straight up.
vec4 weather_tree_snow(vec2 point, float facing, vec3 paint) {
	float value = dot(paint,vec3(0.21,0.72,0.07));
	if (facing < 0.2 || value < 0.29) { return vec4(0.0); }
	float clump = weather_field((floor(point)+vec2(0.5))/5.0+vec2(23.0,61.0),256.0);
	float shelf = smoothstep(0.32,0.62,value);
	float support = mix(facing,shelf,0.53);
	float threshold = 0.68 - weather_snow_cover*0.21 + (clump-0.5)*0.14;
	float cap = smoothstep(threshold-0.065,threshold+0.045,support)
		* smoothstep(0.005,0.18,weather_snow_cover);
	// Keep a short blue underside, soft white mantle and a few bright tips.
	vec3 ink = mix(vec3(0.54,0.655,0.747),vec3(0.691,0.795,0.846),smoothstep(0.418,0.482,value));
	ink = mix(ink,vec3(0.865,0.916,0.929),smoothstep(0.498,0.545,value));
	ink = mix(ink,vec3(1.0,0.992,0.957),smoothstep(0.576,0.655,value));
	return vec4(ink,cap);
}

vec4 weather_puddle(vec2 point, float exposure, float receptivity, out vec2 bank_normal) {
	bank_normal = vec2(0.0);
	if (weather_rain < 0.15 || exposure < 0.95 || receptivity <= 0.0) { return vec4(0.0); }
	// Contours use two-native-pixel clusters within each 16px cell. The grid is
	// world anchored and fixed at every zoom, independently of reflection detail.
	vec2 pixel = floor(point) + vec2(0.5);
	vec3 broad = weather_field_sample(pixel / 64.0 + vec2(83.0,17.0),1024.0);
	vec3 small = weather_field_sample(pixel / 16.0,4096.0);
	float basin = broad.x * 0.78 + small.x * 0.22;
	// A continuous terrain field governs storage, rather than the material
	// beneath this fragment. Good drainage lowers the level smoothly to zero.
	float level = (weather_rain * 0.26 + 0.045) * smoothstep(0.0,0.4,receptivity) + receptivity * 0.14;
	// Analytic world-space slope gives the shallow lip a consistent native
	// pixel width. A noise-value band produced wide, uniform outlines on flats.
	vec2 slope = broad.yz * (0.78 / 64.0) + small.yz * (0.22 / 16.0);
	float distance = (level - basin) / max(length(slope),0.002);
	bank_normal = slope / max(length(slope),0.00001);
	float wet = step(0.0,distance);
	float edge = wet * (1.0 - step(1.0,distance));
	// Small broken wet-soil clusters replace the continuous soft halo. Two
	// hard shallow-water steps keep substrate visible without feathering alpha.
	float damp = step(-2.0,distance) * (1.0 - wet) * step(0.5,weather_hash(floor(pixel / 4.0)));
	float depth = floor(smoothstep(0.5,4.0,distance) * 2.0 + 0.5) * 0.5;
	return vec4(wet,edge,depth,damp);
}

vec3 weather_wet_pigment(vec2 point, vec3 pigment, float exposure, float hard_surface) {
	if (weather_rain <= 0.00001 || exposure < 0.5) { return pigment; }
	// Broad damp areas, not independently sparkling wet pixels. Keep the
	// original material pattern and hue; hard surfaces darken a little more.
	float patch = weather_hash(floor(point / 32.0));
	float damp = weather_rain * exposure * (0.045 + hard_surface * 0.13) * (0.8 + patch * 0.2);
	return pigment * (1.0 - damp);
}

// Darker ground and a brief splash on the exposed side of a roof. The
// hard mask always wins, including single panels and broken buildings.
// On a straight run the two box filters in roof_shelter lose about 1/22
// of their cover per native texel. Use that gradient to find the drip line.
vec2 weather_eave(vec2 point, vec3 roof, float clock) {
	if (weather_rain <= 0.0 || roof.x > 0.0 || roof.y < 0.08 || roof.y >= 0.5) { return vec2(0.0); }
	int side = int(round(roof.z * 255.0));
	if ((side & 1) == 0) { return vec2(0.0); }
	vec2 p = floor(point * 2.0);
	if (side == 1 || side == 5) { p = p.yx; }
	float depth = floor((0.5 - roof.y) * 22.0);
	float edge = p.y - depth * (side <= 3 ? 1.0 : -1.0);
	// One irregular outlet per two metres. Use its fixed address for
	// every frame and both halves of a roof split by a chunk boundary.
	ivec2 slot = ivec2(floor(vec2(p.x,mod(edge,131072.0)) / 32.0));
	vec4 source = rain_tile_drop(slot);
	float dx = abs(mod(p.x,32.0) - floor(5.0 + 22.0 * source.x));
	float dy = abs(depth - floor(3.0 + 4.0 * source.y));
	float wet = (1.0 - smoothstep(0.0,9.0,dx + 2.0 * dy)) * weather_rain;
	float splash = 0.0;
	if (dx <= 2.0 && dy <= 1.0) {
		float phase = rain_field_phase(source,clock);
		if (phase < 0.06 && dy == 0.0 && dx <= 1.0) { splash = 0.72; }
		if (phase >= 0.06 && phase < 0.15 && dx == 2.0 && dy == 1.0) { splash = 0.42; }
	}
	return vec2(wet,splash * rain_field_density(source,weather_rain));
}

float weather_impact(vec2 point, float facing, float clock) {
	if (weather_rain <= 0.00001 || facing <= 0.35) { return 0.0; }
	vec4 data = rain_field_drop(point);
	float density = rain_field_density(data,weather_rain);
	float phase = rain_field_phase(data,clock);
	if (phase < 0.88 || density <= 0.001) { return 0.0; }
	float frame = floor((phase - 0.88) * 25.0);
	vec2 d = rain_field_delta(point,data);
	float hit = float(d.y == 0.0 && d.x == 0.0);
	if (frame == 1.0) {
		hit = float(d.y == -1.0 && abs(d.x) == 1.0);
		hit = max(hit,float(data.x > 0.70 && d.y == -2.0 && abs(d.x) == 2.0)*0.55);
	}
	if (frame == 2.0) { hit = float(d.y == 0.0 && abs(d.x) == 1.0) * 0.45; }
	return hit * smoothstep(0.35,0.85,facing) * density * 0.90;
}
