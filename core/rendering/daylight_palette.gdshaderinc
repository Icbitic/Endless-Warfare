#ifndef TEMPERATE_DAYLIGHT_PALETTE
#define TEMPERATE_DAYLIGHT_PALETTE

// Ambient irradiance in linear light, and the cast-shadow swatch in display RGB.
const vec3 SKY_FILL = vec3(0.19, 0.23, 0.28);
const vec3 CAST_SHADE = vec3(0.74, 0.79, 0.84);
const vec3 MEADOW_DAY = vec3(149.0, 182.0, 108.0) / 255.0;

// Linear sky irradiance is shared by the native and overview passes.
uniform vec4 world_ambient_tint = vec4(1.0, 1.0, 1.0, 0.0);

// Warm horizon bounce in highlights, W drives dusk lamps independently of clouds.
uniform vec4 world_twilight = vec4(0.0);

// Signed phases reverse across the equator. Z and W give the local
// latitude and moisture. The chart supplies its own latitude at each pixel.
uniform vec4 world_season = vec4(0.0);

// These offsets are in the authored sRGB palette. Meadow and leaf litter
// change under the same light as stone, timber, snow and paving.
vec3 meadow_shift(float lat, float humidity) {
	vec2 phase = world_season.xy * sign(lat);
	float temperate = smoothstep(20.0,41.0,abs(lat));
	float fall = smoothstep(0.1,1.0,phase.x) * temperate;
	float dormant = smoothstep(0.06,1.0,phase.y) * temperate;
	float hot = smoothstep(0.23,0.97,-phase.y) * smoothstep(9.0,22.0,abs(lat))
		* (1.0-smoothstep(0.31,0.57,humidity)) * (1.0-temperate);
	return (vec3(34.0,-8.0,-9.0)*fall + vec3(15.0,-6.0,9.0)*dormant + vec3(17.0,-8.0,-6.0)*hot) / 255.0;
}

vec3 ground_dye(vec3 ink, int kind, vec3 shift) {
	// Keep bare earth, rock and paths. Low wet patches keep more green.
	float amount = 0.0;
	if (kind < 2) { amount = kind == 1 ? 1.12 : 1.0; }
	if (kind == 2 || kind == 3) { amount = kind == 2 ? 0.54 : 0.23; }
	if (kind == 16) { amount = 0.21; }
	if (kind == 17) { amount = 0.87; }
	if (kind == 4 || kind == 7 || kind == 8 || kind == 18) { amount = 0.48; }
	return ink + shift*amount;
}

// Warm the faces of the low leaves. Keep petals, bark and outline ink.
vec3 low_leaf_dye(vec3 ink, float bronze) {
	float green = min(ink.g - ink.r + 0.045, ink.g - ink.b);
	float mask = smoothstep(0.022,0.118,green)*smoothstep(0.23,0.66,ink.g);
	vec3 dye = meadow_shift(world_season.z, world_season.w) * vec3(1.44,1.47,1.16);
	return ink + mask * (dye + bronze * vec3(0.139,-0.096,-0.024));
}

vec3 turning_leaves(vec3 ink) {
	return low_leaf_dye(ink,0.0);
}

vec3 sky_light(vec3 base) {
	float value = dot(base, vec3(0.2126, 0.7152, 0.0722));
	vec3 irradiance = world_ambient_tint.rgb + world_twilight.rgb * smoothstep(0.001, 0.090, value);
	return mix(base, vec3(value), world_ambient_tint.a) * irradiance;
}

// Let low sun rake across a horizontal surface without turning the ground
// black below still-lit treetops. The solar energy already fades at sunset.
float ground_exposure(float gain, bool geographic) {
	return geographic ? max(gain, mix(0.51, 1.0, gain)) : gain;
}

// Low sun throws a long silhouette across the clearing. Open ground
// receives cooler sky fill than the sheltered ground below the boughs.
// This changes the shaded swatch only. Coverage stays on the pixel grid.
vec3 cast_pigment(float daylight, float visibility) {
	float low = 1.0 - smoothstep(0.35, 1.0, daylight);
	float openness = smoothstep(0.77, 0.99, visibility);
	return mix(CAST_SHADE, vec3(0.788, 0.859, 1.125), low * openness);
}

// Give a group of neighbouring crowns a shared warm or cool leaf tone.
// Integer frequencies keep it continuous across the wrapped world.
float grove_warmth(vec2 point) {
	vec2 phase = point * (TAU / 65536.0);
	float grove = sin(dot(phase, vec2(227.0, -163.0)));
	float fringe = cos(dot(phase, vec2(337.0, 409.0)));
	return smoothstep(-0.88, 0.88, grove + 0.68 * fringe);
}

vec3 grove_tint(vec3 colour, float warmth) {
	// Keep the common contour and brown branch colours across the stand.
	float leaf = smoothstep(0.055, 0.23, colour.g) * smoothstep(-0.05, 0.01, colour.g - colour.r);
	vec3 tint = mix(vec3(0.77, 0.92, 1.06), vec3(1.18, 1.075, 0.88), warmth);
	// Evergreens keep their green, even among copper ferns.
	tint *= vec3(1.0) + meadow_shift(world_season.z,world_season.w)*vec3(0.69,0.73,0.49);
	return mix(vec3(1.0), tint, leaf);
}

float pixel_shadow_light(float coverage) {
	// Soft coverage on painted object receivers.
	return smoothstep(0.10, 0.90, coverage);
}

float ground_shadow_light(float coverage) {
	// Keep nearly all ground pixels on a solid swatch. Leave a narrow ramp
	// at half coverage so small changes in the shadow map do not flip pixels.
	return clamp((coverage - 0.47) / 0.16, 0.0, 1.0);
}

// Skylight softens the saturated upper leaves and opens the deepest leaf clusters.
// Apply to the single painted sprite in unit daylight, before sun energy and weather.
vec3 canopy_daylight(vec3 pigment) {
	float luminance = dot(pigment, vec3(0.2126, 0.7152, 0.0722));
	return mix(pigment, vec3(luminance), 0.29) * vec3(0.90, 0.94, 0.99)
		+ vec3(0.014, 0.020, 0.024);
}

#endif
