// Local coastal approximation in game units, not a fluid solver. The primary
// offshore swell supplies the arrival phase and incident height. Bathymetry
// transforms that wave; a bounded ballistic swash follows its arrival.
const float WATER_SWELL_PERIOD = 12.0;
const vec2 WATER_SWELL_FREQUENCY = vec2(-128.0, 192.0) / 65536.0;

// Finite-depth phase and group speeds. One Newton correction of kh solves
// omega^2 = g k tanh(kh) to useful presentation accuracy without an iteration
// loop. Gravity is scaled to the offshore wavelength and period, not metres.
vec2 water_wave_speeds(float depth) {
	float h = max(0.18, depth);
	float deep_speed = 1.0 / (length(WATER_SWELL_FREQUENCY) * WATER_SWELL_PERIOD);
	float x = TAU * h * 8.0 / (WATER_SWELL_PERIOD * deep_speed);
	float kh = x / sqrt(tanh(x));
	float th = tanh(kh);
	kh -= (kh * th - x) / (th + kh * (1.0 - th * th));
	float speed = TAU * h * 8.0 / (WATER_SWELL_PERIOD * kh);
	float group = speed * 0.5 * (1.0 + 2.0 * kh / sinh(2.0 * kh));
	return vec2(speed, group);
}

float water_packet(vec2 point, vec2 seed, float t) {
	float packet = texture(water_noise, point / 2048.0 + seed + vec2(-t, t) / 240.0).b;
	return mix(0.22, 1.0, smoothstep(0.25, 0.72, packet));
}

vec2 water_swash_event(vec2 anchor, vec2 seed, float arrival, float shore_depth, float bank_slope, float exposure, float runup_limit) {
	float energy = water_packet(anchor, seed, arrival) * mix(0.30, 1.0, exposure);
	float height = 0.28 + 1.65 * energy;
	float reach = height * 0.80 * 8.0 / bank_slope;
	reach *= (1.0 - smoothstep(3.0, 10.0, shore_depth)) * mix(0.20, 1.0, exposure);
	float tongue = texture(water_noise, anchor / 256.0 + seed + vec2(arrival, -arrival) / 120.0).g;
	reach = runup_limit * (1.0 - exp(-reach * mix(0.55, 1.35, smoothstep(0.20, 0.80, tongue)) * 1.5 / runup_limit));
	return vec2(reach, energy);
}

vec4 water_swash_clock(vec2 anchor, vec2 seed, float t) {
	float warp = (texture(water_noise, anchor / 512.0 + seed).r - 0.5) * 2.4 / TAU;
	vec2 shape = texture(water_noise, anchor / 256.0 + seed).ga;
	warp += (shape.x - 0.5) * 0.08;
	float cycle = t / WATER_SWELL_PERIOD - dot(anchor, WATER_SWELL_FREQUENCY) - warp;
	return vec4(cycle, (fract(cycle + 0.25) - 0.25) * WATER_SWELL_PERIOD, shape);
}

vec2 water_bank_profile(float shore, float depth, float slope) {
	return vec2(max(0.18, depth - max(shore, 0.0) * slope / 8.0), 0.16 + slope * 0.18);
}

// One shared trajectory feeds both physical diagnostics and the rounded tile
// waterline. Corner queries omit wave dispersion, foam and wetness history.
vec4 water_swash_trajectory(float age, float reach, float bank_slope) {
	float deep_speed = 1.0 / (length(WATER_SWELL_FREQUENCY) * WATER_SWELL_PERIOD);
	float gravity = TAU * deep_speed / (WATER_SWELL_PERIOD * 8.0);
	float deceleration = 8.0 * (gravity * bank_slope + 3.0);
	float up_time = sqrt(2.0 * reach / deceleration);
	float back_time = clamp(sqrt(2.0 * reach / (8.0 * gravity * bank_slope * 0.55)), 1.4, 4.4);
	float end = up_time + back_time;
	float up = clamp(age / max(0.01, up_time), 0.0, 1.0);
	float back = clamp((age - up_time) / back_time, 0.0, 1.0);
	float runup = reach * (2.0 * up - up * up) * (1.0 - back * back);
	float flow = age < up_time ? deceleration * (up_time - age) : -2.0 * reach * back / back_time;
	flow *= step(0.0, age) * (1.0 - step(end, age));
	return vec4(runup, flow, up_time, end);
}

float water_swash_offset(vec4 clock, vec4 trajectory, float exposure) {
	float outline = (clock.z + clock.w - 1.0) * 1.5 * smoothstep(0.20, 0.75, exposure);
	float drawdown = smoothstep(trajectory.w - 0.7, trajectory.w, clock.y)
		* (1.0 - smoothstep(trajectory.w + 1.0, trajectory.w + 2.0, clock.y)) * 0.75;
	return max(-0.75, outline + trajectory.x - drawdown);
}

float water_bank_edge(vec2 point, vec4 field, vec4 coast, vec2 seed, float t) {
	float shore = (field.g - 0.5) * 224.0;
	if (shore < -40.0 || shore > 2.0) { return shore; }
	vec2 outward = coast.rg * 2.0 - 1.0;
	outward = dot(outward, outward) > 0.02 ? normalize(outward) : vec2(0.6, -0.8);
	vec2 anchor = point - outward * shore;
	vec4 clock = water_swash_clock(anchor, seed, t);
	vec2 profile = water_bank_profile(shore, field.r * field.r * 128.0, field.a * 4.0);
	float reach = water_swash_event(anchor, seed, t - clock.y, profile.x, profile.y, coast.b, 28.0).x;
	vec4 trajectory = water_swash_trajectory(clock.y, reach, profile.y);
	return shore + water_swash_offset(clock, trajectory, coast.b);
}

void water_coastal_motion(inout WaterMotion motion, vec2 point, vec2 outward, float shore, float depth,
		float seabed_slope, float exposure, float pond, float t, vec2 seed, float runup_limit) {
	if (pond > 0.5) {
		// Basin ripples never acquire ocean breakers or a large beach surge.
		float ripple = 0.5 + 0.5 * sin(TAU * (t / WATER_SWELL_PERIOD - dot(point, WATER_SWELL_FREQUENCY)));
		motion.runup = ripple * 0.7;
		motion.edge = shore + motion.runup;
		motion.wet = step(0.0, shore + 1.0);
		return;
	}
	float coastal = (1.0 - smoothstep(48.0, 104.0, shore)) * (1.0 - smoothstep(10.0, 26.0, depth));
	if (coastal < 0.001 || shore < -40.0) { return; }

	// Signed distance also projects inland beach pixels back to the waterline.
	// Their swash receives the very same crest, rather than a new phase on sand.
	vec2 anchor = point - outward * shore;
	vec4 clock = water_swash_clock(anchor, seed, t);
	vec2 bank_shape = clock.zw;
	float shore_cycle = clock.x;
	float shore_age = clock.y;
	float local_energy = water_packet(anchor, seed, t) * mix(0.30, 1.0, exposure);
	float incident_height = 0.28 + 1.65 * local_energy;
	vec2 speeds = water_wave_speeds(depth);
	float deep_speed = 1.0 / (length(WATER_SWELL_FREQUENCY) * WATER_SWELL_PERIOD);
	// Approximate the travel integral over a locally sloping seabed. It becomes
	// the shallow-water linear-profile integral as c approaches sqrt(g h).
	vec2 profile = water_bank_profile(shore, depth, seabed_slope);
	float shore_depth = profile.x;
	float gravity = TAU * deep_speed / (WATER_SWELL_PERIOD * 8.0);
	float shore_speed = min(deep_speed, 8.0 * sqrt(gravity * shore_depth));
	float travel = 2.0 * max(shore, 0.0) / (speeds.x + shore_speed);
	float local_phase = TAU * (shore_cycle + travel / WATER_SWELL_PERIOD);
	float age = (fract(local_phase / TAU + 0.5) - 0.5) * WATER_SWELL_PERIOD;

	// Energy-flux shoaling increases height as group speed falls. Breaking is
	// depth limited (H/h around 0.78), not disabled merely because a coast is steep.
	float shoaling = sqrt(deep_speed * 0.5 / speeds.y);
	float ratio = incident_height * shoaling / max(depth, 0.18);
	float breaking = smoothstep(0.55, 0.90, ratio) * coastal;
	float height = min(incident_height * shoaling, 0.78 * max(depth, 0.18));
	float steepening = smoothstep(0.15, 0.78, ratio);
	float raised = cos(local_phase) + steepening * (cos(local_phase * 2.0) * 0.25 + sin(local_phase * 2.0) * 0.15);
	float tilted = sin(local_phase) + steepening * (sin(local_phase * 2.0) * 0.5 - cos(local_phase * 2.0) * 0.30);
	motion.height = mix(motion.height, raised * height / (0.65 + incident_height), coastal);
	motion.slope = mix(motion.slope, outward * tilted * min(1.6, shoaling) * local_energy, coastal);
	motion.breaking = breaking;

	// Freeze launch energy at this crest's arrival. Increasing wave-set energy
	// during a retreat cannot inflate a swash sheet which is already draining.
	float bank_slope = profile.y;
	// Smooth saturation keeps unequal tongues even in a strong set. Clamping
	// many neighbouring launch heights to 28 produced flat, artificial caps.
	vec2 event = water_swash_event(anchor, seed, t - shore_age, shore_depth, bank_slope, exposure, runup_limit);
	float reach = event.x;
	float event_energy = event.y;
	vec4 trajectory = water_swash_trajectory(shore_age, reach, bank_slope);
	float uprush_time = trajectory.z;
	float end = trajectory.w;
	float up = clamp(shore_age / max(0.01, uprush_time), 0.0, 1.0);
	float runup = trajectory.x;
	float velocity = trajectory.y;
	motion.runup = runup;
	motion.flow = velocity;
	// The generated coast fixes the seaward limit. Broad tongues may climb the
	// beach, but noise/drawdown cannot invent dry promontories beyond that coast.
	float outline = (bank_shape.x + bank_shape.y - 1.0) * 1.5 * smoothstep(0.20, 0.75, exposure);
	motion.edge = shore + water_swash_offset(clock, trajectory, exposure);
	motion.wet = smoothstep(-1.0, 2.0, motion.edge + 0.75);
	if (shore < 2.0) {
		// Retain the actual footprints of this and two previous crests. A new
		// cycle cannot erase the damp bank, and a weak wave cannot replace a
		// stronger wave's higher mark. History is a bounded analytic evaluation:
		// no per-frame buffers, residency resets or wetness simulation messages.
		float drying = texture(water_noise, point / 128.0 + seed).r;
		for (int previous = 0; previous < 3; previous++) {
			float elapsed = shore_age + float(previous) * WATER_SWELL_PERIOD;
			float previous_reach = previous == 0 ? reach
				: water_swash_event(anchor, seed, t - elapsed, shore_depth, bank_slope, exposure, runup_limit).x;
			float previous_up = previous == 0 ? 2.0 * up - up * up : 1.0;
			float footprint = smoothstep(-1.0, 2.0, shore + outline + previous_reach * previous_up + 0.75);
			// Fade colour in place over several swells, rather than shrinking a
			// parallel outline. Lifetime is below the oldest retained crest's age
			// at rollover, so discarding it cannot introduce a clock seam.
			float moisture = 1.0 - smoothstep(6.0, 28.0 + drying * 4.0, elapsed);
			motion.wet = max(motion.wet, footprint * moisture * step(0.0, elapsed));
		}
	}

	// Foam samples move with the bore and then with the swash displacement.
	// Large broken ribbons and a few trailing fragments replace a fine noise coat.
	float transport = mix(runup, max(0.0, age) * speeds.x * 0.65, smoothstep(0.0, 12.0, shore));
	vec2 carried = point + outward * transport;
	vec2 blocks = floor(carried / vec2(3.0, 2.0)) * vec2(3.0, 2.0);
	vec2 foam_noise = texture(water_noise, blocks / vec2(128.0, 64.0) + seed).bg;
	float ribbon = smoothstep(0.25, 0.58, foam_noise.x);
	float head = (1.0 - smoothstep(0.04, 0.34, abs(age - 0.10))) * (0.45 + ribbon * 0.55);
	float tail = smoothstep(0.22, 0.48, age) * (1.0 - smoothstep(0.65, 1.8, age))
		* smoothstep(0.60, 0.78, foam_noise.x) * 0.45;
	float ocean_foam = (head + tail) * breaking * mix(0.65, 1.0, local_energy) * smoothstep(-4.0, 8.0, shore);
	float sheet = step(0.0, motion.edge) * (1.0 - smoothstep(4.0, 12.0, shore));
	float alive = step(0.0, shore_age) * (1.0 - smoothstep(uprush_time + 0.25, end, shore_age));
	float tip = (1.0 - smoothstep(0.7, 3.5, abs(motion.edge - 1.0))) * (0.55 + ribbon * 0.45);
	float drain = smoothstep(uprush_time, uprush_time + 0.4, shore_age)
		* smoothstep(0.60, 0.78, foam_noise.x) * 0.38;
	float swash_foam = (tip + drain) * sheet * alive * mix(0.25, 1.0, event_energy) * smoothstep(0.12, 0.65, exposure);
	motion.foam = clamp(max(ocean_foam, swash_foam), 0.0, 1.0);
	motion.face = (1.0 - smoothstep(0.15, 0.85, abs(age + 0.16))) * coastal
		* mix(0.25, 1.0, breaking) * (0.65 + ribbon * 0.35) * smoothstep(-6.0, 12.0, shore);
	motion.hollow = (1.0 - smoothstep(0.10, 0.60, abs(age + 0.48))) * breaking * smoothstep(-6.0, 12.0, shore);
	motion.slope += outward * velocity * 0.02 * sheet;
}
