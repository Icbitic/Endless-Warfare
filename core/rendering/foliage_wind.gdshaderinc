uniform bool environmental_animation = true;
uniform float animation_time = -1.0;
uniform float wind_strength = 1.0;
uniform vec2 presentation_origin = vec2(0.0);

vec2 presentation_point(vec2 point) {
	return mod(point + presentation_origin, vec2(65536.0));
}

// Each front has its own arrival, rise, release and strength. The complete
// pattern repeats after 48 seconds, including across the wrapped map seam.
const vec4 WOODLAND_FRONTS[6] = vec4[6](
	vec4(0.38, 1.62, 4.96, 0.87),
	vec4(1.90, 0.96, 3.88, 0.39),
	vec4(0.72, 1.32, 4.64, 1.00),
	vec4(0.28, 1.72, 4.20, 0.53),
	vec4(2.06, 1.22, 4.47, 0.79),
	vec4(0.76, 1.06, 3.60, 0.34)
);

float cloth_gust(vec2 address, float clock) {
	vec2 uv = address / 65536.0;
	// A gust takes about a second to pass ten diagonal cells. Its strongest
	// part travels in a few lanes, with quiet pockets in between. Move the
	// lanes between gusts so neighbouring flags catch the same front.
	float local_time = mod(clock + 1.75 - dot(uv, vec2(576.0, 288.0)), 48.0);
	int index = min(int(local_time / 8.0), 5);
	vec4 front = WOODLAND_FRONTS[index];
	float lane = sin(TAU * dot(uv, vec2(-173.0, 346.0)) + float(index) * 2.4);
	float shelter = cos(TAU * dot(uv, vec2(619.0, 211.0)));
	float exposure = smoothstep(-0.82, 0.88, lane + 0.45 * shelter);
	float age = mod(local_time, 8.0) - front.x - 0.06;
	float buildup = smoothstep(0.0, front.y, age);
	float release = 1.0 - smoothstep(front.y + 0.24, front.z, age);
	return wind_strength * mix(0.18, 0.92, exposure) * front.w * buildup * release;
}
