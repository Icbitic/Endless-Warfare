// Colour belongs to the planted root. The same frond keeps its shade in
// wind, at the island seam and in the reflected view.
varying flat float prop_bronze;

float bracken_patch(vec2 address) {
	float fall = smoothstep(0.12,0.97,world_season.x * sign(world_season.z))
		* smoothstep(23.0,46.0,abs(world_season.z));
	if (fall <= 0.0) { return 0.0; }
	return fall * smoothstep(0.17,0.89,grove_warmth(address));
}

// A tiny flower can be smaller than one display pixel. Gather its neighbours
// so a single dark rim texel does not stand in for the entire flower. Stay
// inside the registered sprite, with the same footprint on a packed atlas.
vec3 woodland_ink(sampler2D art, ivec2 address, ivec2 origin, int side, float stride) {
	vec3 paint = texelFetch(art, address, 0).rgb;
	if (stride <= 1.25) { return paint; }
	const ivec2 offsets[4] = ivec2[4](ivec2(-1,0), ivec2(1,0), ivec2(0,-1), ivec2(0,1));
	ivec2 last = origin + ivec2(side - 1);
	vec4 cluster = vec4(paint, 1.0);
	for (int i = 0; i < 4; i++) {
		ivec2 p = address + offsets[i];
		if (any(lessThan(p, origin)) || any(greaterThan(p, last))) { continue; }
		vec4 tap = texelFetch(art, p, 0);
		cluster += vec4(tap.rgb * tap.a, tap.a);
	}
	return mix(paint, cluster.rgb / cluster.a, smoothstep(1.25, 2.5, stride));
}

// WoodlandPropGeometry.Surface. Only objects above ground have dry
// feet. Higher positive values locate the roof edge in the painting.
const int PROP_SUBMERGED = -2;
const int PROP_BLOSSOM = -1;

vec3 woodland_paint(sampler2D art, ivec2 address, ivec2 origin, int side, float stride,
		vec2 point, float up, float height, int surface, float depth, vec2 sun) {
	vec3 paint = woodland_ink(art, address, origin, side, stride);
	if (surface == PROP_SUBMERGED) {
		paint = submerged_pigment(paint, depth);
	} else if (depth != 0.0 && address.y >= origin.y + side - 2) {
		// A narrow wet edge follows the native silhouette, with a few sunlit
		// pixels along the lowest row. Sample the same depth as the water.
		float level = abs(depth);
		vec3 water = water_column_pigment(level,float(depth < 0.0),exp2(-level * 0.11));
		float clock = environmental_animation && prop_motion_enabled ? woodland_motion_time() : 0.0;
		float wave = sin(TAU * fract(dot(point / 65536.0,vec2(11786.0,5528.0)) - mod(clock,4.0) * 0.25));
		float toe = float(address.y == origin.y + side - 1);
		vec3 wet = water * mix(0.62, 1.35, smoothstep(0.42,0.93,wave));
		paint = mix(paint, wet, 0.14 + toe * 0.69);
	} else {
		vec3 source = paint;
		paint = low_leaf_dye(source,prop_bronze);
		if (surface == PROP_BLOSSOM) {
			// Dry blossoms survive after the snow melts. Sample the petal
			// mask from original ink so turning leaves never become flowers.
			// In the far north and south, the flowering season is shorter.
			float latitude = abs(world_season.z);
			float cold = world_season.y * sign(world_season.z) + 0.76 * smoothstep(47.0,72.0,latitude);
			float winter = smoothstep(0.15,0.81,cold) * smoothstep(30.0,49.0,latitude);
			float dry = max(winter,smoothstep(0.04,0.42,weather_snow_cover));
			float petal = smoothstep(0.42,0.64,source.r) * smoothstep(-0.055,0.025,source.r - source.g);
			vec3 seed = mix(vec3(0.37,0.31,0.27),vec3(0.75,0.68,0.50),smoothstep(0.57,0.99,source.r));
			paint = mix(paint,seed,petal * dry);
		}
		if (weather_snow_cover > 0.00001) {
			paint = weather_prop_snow(paint, up, height, point, sun, art, address, address.y - origin.y, surface);
		}
	}
	return world_native_linear(palette_source(paint));
}

// Only the painted glazing or embers can emit light. Keep ironwork, stone
// and the outline legible even when the ground below the prop is lit.
vec3 fixture_emission(vec4 well, vec2 texel, vec3 pigment) {
	if (well.w <= 0.0) { return vec3(0.0); }
	vec2 p = abs(texel + 0.5 - well.xy) / well.zw;
	float edge = max(p.x, p.y);
	float amber = smoothstep(0.015, 0.33, pigment.r - pigment.b);
	float core = 1.0 - smoothstep(0.60, 1.18, edge);
	float surround = 1.0 - smoothstep(0.68, 2.2, length(p));
	vec3 glass = vec3(1.0,0.48,0.09) * (0.22 + 1.35 * amber);
	return (pigment * surround * vec3(0.95,0.38,0.13) + glass * core * smoothstep(0.016,0.08,pigment.r)) * world_twilight.w;
}
