// Cosmetic wave motion on native world pixels. Both render paths share one
// swell -> breaker -> swash cycle; nothing here changes the terrain or sea level.
struct WaterMotion {
	float edge;
	float wet;
	float foam;
	float face;
	float height;
	float glint;
	vec2 distortion;
};

float water_runup(float phase) {
	// Shoaling slows the incoming crest before a short rush up the beach, then
	// gravity draws the sheet back more slowly. Its arrival matches the breaker.
	return smoothstep(0.30, 0.49, phase) * (1.0 - smoothstep(0.49, 0.98, phase));
}

WaterMotion water_motion(vec2 point, float shore, float depth, float pond, float t, vec2 broad) {
	WaterMotion motion;
	// Long swells carry the lighting, glints and reflection distortion together.
	// Unequal integer spatial frequencies keep the floating-origin phase exact.
	float primary = dot(point, vec2(128.0, 640.0)) * TAU / 65536.0
		- t * TAU / 8.0 + (broad.r - 0.5) * 1.2;
	float secondary = dot(point, vec2(-256.0, 512.0)) * TAU / 65536.0
		- t * TAU / 12.0 + (broad.g - 0.5) * 0.8;
	motion.height = sin(primary) * 0.72 + sin(secondary) * 0.28;
	float slope = cos(primary) * 0.72 + cos(secondary) * 0.28;
	float ripple = sin(dot(point, vec2(256.0, 2048.0)) * TAU / 65536.0 - t * TAU / 4.0);
	motion.distortion = round(vec2(ripple * 1.2 + slope * 1.1, slope * 0.65) * mix(1.0, 0.45, pond));

	// Six-second arrivals sit inside slower wave sets. Broad phase variation
	// bends crests around the coast without independently wobbling each tile.
	float phase = fract(t / 6.0 + (broad.r - 0.5) * 0.16);
	float wave_set = 0.78 + 0.22 * sin(t * TAU / 30.0 + broad.g * TAU);
	float reach = mix(7.5, 1.0, pond) * (0.80 + broad.g * 0.20) * mix(0.72, 1.0, wave_set);
	float wash = water_runup(phase);
	motion.edge = shore + wash * reach;
	float previous = water_runup(fract(phase - 0.16));
	motion.wet = step(0.0, shore + max(wash, previous) * reach + 1.5);

	// A continuous front travels from offshore to the same advancing sand edge.
	// Shore distance refracts it around headlands; the fronts never restart at a
	// chunk boundary. Breakers fade on retreat instead of crawling back offshore.
	float bend = sin(dot(point, vec2(768.0, 384.0)) * TAU / 65536.0 + broad.g * 2.0) * 2.0;
	float front = 36.0 * (1.0 - smoothstep(0.0, 0.32, phase)) - wash * reach
		+ bend * (1.0 - smoothstep(0.12, 0.32, phase));
	float behind = shore - front;
	float arrival = smoothstep(0.01, 0.09, phase) * (1.0 - smoothstep(0.49, 0.66, phase));
	float shoaling = (1.0 - smoothstep(8.0, 18.0, depth)) * (1.0 - pond);
	vec2 blocks = floor(point / vec2(3.0, 2.0)) * vec2(3.0, 2.0);
	float ribbon = texture(water_noise, blocks / vec2(128.0, 64.0) + vec2(t, -t) / 240.0).b;
	float broken = step(0.46, ribbon);
	float swell_phase = fract(primary / TAU);
	motion.glint = step(0.235, swell_phase) * (1.0 - step(0.25, swell_phase))
		* step(0.56, ribbon) * smoothstep(12.0, 48.0, shore) * (1.0 - pond);
	motion.foam = step(0.0, behind) * (1.0 - step(1.25, behind)) * broken * arrival * shoaling;
	// A wider translucent shoulder supports the thin cream crest. Three tones
	// give it volume, without fuzzy foam ribbons or a solid ring round the island.
	motion.face = floor((1.0 - smoothstep(0.0, 5.0, abs(behind - 2.0))) * 3.0) / 3.0
		* arrival * shoaling * mix(0.25, 1.0, broken);
	return motion;
}
