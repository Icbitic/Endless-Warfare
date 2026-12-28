// A restrained fluctuation in radiance, never in the footprint of a light.
// Integer cell phase repeats at the chunk width. A lamp and every
// surface it lights, even in a neighbouring chunk, share one flicker.
float wick_energy(ivec2 cell) {
	if (!environmental_animation) { return 1.0; }
	float phase = mod(animation_time < 0.0 ? TIME : animation_time,240.0) * (TAU / 240.0);
	float shift = float((cell.x * 11 + cell.y * 7) & 31) * (TAU / 32.0);
	return 1.0 + 0.027 * sin(phase * 164.0 + shift) + 0.016 * sin(phase * 301.0 - shift*3.0);
}

// Quantise the static light field in perceptual steps on the native
// surface. Flicker is applied afterwards so no edge can breathe or crawl.
float painted_light(float energy) {
	float step_value = floor(sqrt(max(energy, 0.0)) * 18.0 + 0.5) / 18.0;
	return mix(energy,step_value * step_value,0.79);
}

// Yard fixtures use the same source for paving, loose ground and objects.
// Work in cells from the nearest visible fixture. The bread oven opens
// towards +Z while a lantern spills light on every side.
vec3 yard_colour(bool oven) {
	return oven ? vec3(1.0,0.405,0.105) : vec3(1.0,0.61,0.24);
}

vec3 yard_light(vec3 ray, bool oven, vec3 normal) {
	float dist2 = dot(ray, ray);
	float reach = max(0.0,1.0 - dist2 * (oven ? 0.092 : 0.081));
	float incidence = max(0.0,dot(ray,normal)) * inversesqrt(max(0.01,dist2));
	float facing = oven ? smoothstep(-0.21,0.83,-ray.z) : 1.0;
	float energy = reach * reach * (0.19 + 1.02 * incidence) * mix(0.10,1.0,facing);
	return yard_colour(oven) * painted_light(energy * (oven ? 1.68 : 1.16));
}

ivec2 yard_offset_cells(int code) {
	int k = (code - 1) % 49;
	return ivec2(k % 7 - 3, k / 7 - 3);
}

vec3 yard_ray(int code, vec3 point) {
	vec2 delta = vec2(yard_offset_cells(code));
	return vec3(delta.x, code <= 49 ? 0.71 : 1.40, delta.y) - point;
}
