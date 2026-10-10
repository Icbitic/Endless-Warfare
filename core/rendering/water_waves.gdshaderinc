// A small directional swell bank, moving wave groups and a depth/exposure-aware
// coast. Every frequency closes over the world phase and 240-second clock.
struct WaterMotion {
	float edge;
	float wet;
	float foam;
	float face;
	float height;
	float glint;
	float energy;
	vec2 slope;
	vec2 distortion;
};

float water_runup(float phase) {
	return smoothstep(0.30, 0.49, phase) * (1.0 - smoothstep(0.49, 0.98, phase));
}

WaterMotion water_motion(vec2 point, float shore, float depth, float seabed_slope, float pond, float t, vec2 broad, vec4 coast, vec2 seed) {
	WaterMotion motion;
	vec2 outward = coast.rg * 2.0 - 1.0;
	outward = dot(outward, outward) > 0.02 ? normalize(outward) : vec2(0.6, -0.8);
	float exposure = coast.b;
	// Unequal swells travel with the prevailing southwest wind. Broad envelopes
	// leave real lulls between sets; wave energy is never independent pixel noise.
	float packet = texture(water_noise, point / 2048.0 + seed + vec2(-t, t) / 240.0).b;
	motion.energy = mix(0.22, 1.0, smoothstep(0.25, 0.72, packet)) * mix(0.30, 1.0, exposure);
	motion.energy *= mix(1.0, 0.16, pond);
	float primary = TAU * (dot(point, vec2(-128.0, 192.0)) / 65536.0 - t / 12.0) + (broad.r - 0.5) * 2.4;
	float secondary = TAU * (dot(point, vec2(-384.0, 256.0)) / 65536.0 - t / 8.0) + (broad.g - 0.5) * 1.4;
	float ripple = TAU * (dot(point, vec2(-256.0, 768.0)) / 65536.0 - t / 5.0);
	motion.height = (sin(primary) * 0.65 + sin(secondary) * 0.25 + sin(ripple) * 0.10) * motion.energy;
	motion.slope = (vec2(-0.55, 0.83) * cos(primary) * 0.65 + vec2(-0.83, 0.55) * cos(secondary) * 0.5
		+ vec2(-0.32, 0.95) * cos(ripple) * 0.24) * motion.energy;

	// The nearest shore is the wave's arrival anchor. Different stretches of
	// coastline receive the same set at different times, without per-chunk phases.
	vec2 anchor = point - outward * max(shore, 0.0);
	float phase = fract(t / 8.0 + dot(anchor, vec2(32.0, 16.0)) / 65536.0 + (broad.g - 0.5) * 0.16);
	float strength = mix(0.45, 1.0, smoothstep(0.22, 0.72, packet));
	float steepness = smoothstep(0.15, 0.80, seabed_slope);
	float shallow = 1.0 - smoothstep(12.0, 26.0, depth);
	float reach = mix(mix(2.0, 8.5, exposure) * strength * mix(1.0, 0.35, steepness) * shallow, 0.7, pond);
	float wash = water_runup(phase);
	motion.edge = shore + wash * reach;
	motion.wet = step(0.0, shore + max(wash, water_runup(fract(phase - 0.14))) * reach + 1.25);
	float bend = sin(primary * 0.5 + broad.g * 2.0) * 2.0;
	float width = mix(46.0, 24.0, steepness) * mix(0.75, 1.0, exposure);
	float front = width * (1.0 - smoothstep(0.0, 0.32, phase)) - wash * reach
		+ bend * (1.0 - smoothstep(0.12, 0.32, phase));
	float behind = shore - front;
	float arrival = smoothstep(0.01, 0.09, phase) * (1.0 - smoothstep(0.49, 0.68, phase));
	float shoaling = (1.0 - smoothstep(7.0, 18.0, depth)) * (1.0 - pond);
	float breaking = smoothstep(0.22, 0.68, exposure) * strength * shoaling * arrival;
	vec2 blocks = floor(point / vec2(3.0, 2.0)) * vec2(3.0, 2.0);
	float ribbon = texture(water_noise, blocks / vec2(128.0, 64.0) + seed + vec2(t, -t) / 240.0).b;
	float broken = step(mix(0.62, 0.43, exposure), ribbon);
	motion.foam = step(0.0, behind) * (1.0 - step(mix(1.0, 2.0, exposure), behind)) * broken * breaking;
	motion.face = floor((1.0 - smoothstep(0.0, 6.0, abs(behind - 2.5))) * 3.0) / 3.0
		* breaking * mix(0.3, 1.0, broken);
	// Broad swell faces feed the nearshore shoulder, rather than showing an
	// unrelated foam animation over an otherwise flat surface.
	float coastal = (1.0 - smoothstep(24.0, 80.0, shore)) * shoaling;
	motion.height = mix(motion.height, cos(behind * TAU / 64.0) * motion.energy, coastal * arrival);
	motion.slope = mix(motion.slope, outward * sin(behind * TAU / 64.0) * motion.energy, coastal * arrival);
	float crest = fract(primary / TAU);
	motion.glint = step(0.12, crest) * (1.0 - step(0.13, crest)) * step(0.56, ribbon)
		* smoothstep(20.0, 64.0, shore) * motion.energy * (1.0 - pond);
	motion.distortion = round(motion.slope * vec2(3.5, 1.8) + vec2(sin(ripple), 0.0) * mix(0.7, 0.35, pond));
	return motion;
}
