// A directional swell bank supplies both offshore shading and coastal arrival.
// Every frequency closes over the world phase and 240-second clock.
struct WaterMotion {
	float edge;
	float wet;
	float foam;
	float face;
	float hollow;
	float height;
	float glint;
	float energy;
	float runup;
	float flow;
	float breaking;
	vec2 slope;
	vec2 distortion;
};

#include "res://core/rendering/water_coast.gdshaderinc"

WaterMotion water_motion(vec2 point, float shore, float depth, float seabed_slope, float pond, float t, vec2 broad, vec4 coast, vec2 seed) {
	WaterMotion motion;
	vec2 outward = coast.rg * 2.0 - 1.0;
	outward = dot(outward, outward) > 0.02 ? normalize(outward) : vec2(0.6, -0.8);
	float exposure = coast.b;
	// Unequal swells travel southwest. Broad envelopes leave lulls between sets;
	// there is no unrelated shoreline clock or independent per-pixel wave energy.
	motion.energy = water_packet(point, seed, t) * mix(0.30, 1.0, exposure) * mix(1.0, 0.16, pond);
	float primary = TAU * (dot(point, WATER_SWELL_FREQUENCY) - t / WATER_SWELL_PERIOD) + (broad.r - 0.5) * 2.4;
	float secondary = TAU * (dot(point, vec2(-384.0, 256.0)) / 65536.0 - t / 8.0) + (broad.g - 0.5) * 1.4;
	float ripple = TAU * (dot(point, vec2(-256.0, 768.0)) / 65536.0 - t / 5.0);
	motion.height = (cos(primary) * 0.65 + sin(secondary) * 0.25 + sin(ripple) * 0.10) * motion.energy;
	motion.slope = (-vec2(-0.55, 0.83) * sin(primary) * 0.65 + vec2(-0.83, 0.55) * cos(secondary) * 0.5
		+ vec2(-0.32, 0.95) * cos(ripple) * 0.24) * motion.energy;
	motion.edge = shore;
	motion.wet = step(0.0, shore + 0.75);
	motion.foam = 0.0;
	motion.face = 0.0;
	motion.hollow = 0.0;
	motion.runup = 0.0;
	motion.flow = 0.0;
	motion.breaking = 0.0;
	water_coastal_motion(motion, point, outward, shore, depth, seabed_slope, exposure, pond, t, seed);
	float ribbon = texture(water_noise, point / vec2(128.0, 64.0) + seed).b;
	float crest = fract(primary / TAU);
	motion.glint = step(0.98, crest) * step(0.56, ribbon)
		* smoothstep(20.0, 64.0, shore) * motion.energy * (1.0 - pond);
	motion.distortion = round(motion.slope * vec2(3.5, 1.8) + vec2(sin(ripple), 0.0) * mix(0.7, 0.35, pond));
	return motion;
}
