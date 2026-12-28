// The GPU drop, its landing splash and its water ring share one world site
// and clock. Integers match FoliageChunkBuilder._hash, including signed maps.
uint precipitation_hash(uvec2 cell, uint salt) {
	uint value = (cell.x * 73856093u ^ cell.y * 19349663u ^ salt * 83492791u) & 2147483647u;
	value = ((value ^ (value >> 16u)) * 73244475u) & 2147483647u;
	return value ^ (value >> 16u);
}

vec4 precipitation_sample(ivec2 address, int slot, int count) {
	uvec2 cell = uvec2(address);
	uint bits = precipitation_hash(cell,1380010318u ^ (uint(slot) * 127u));
	uint phase = precipitation_hash(cell,1146244944u ^ uint(slot));
	return vec4(float(bits & 65535u) / 65535.0,float((bits >> 16u) & 65535u) / 65535.0,
		float(phase & 65535u) / 65535.0, float(slot) / float(count));
}

vec4 rain_tile_drop(ivec2 cell) {
	return precipitation_sample(cell & ivec2(2047), 0, 1);
}

vec4 rain_field_drop(vec2 point) {
	return rain_tile_drop(ivec2(floor(point / 32.0)));
}

float rain_field_phase(vec4 data, float clock) {
	// Integral cycles in 240 seconds keep the water and particle clocks joined.
	float speed = (204.0 + floor(data.x * 44.0)) / 240.0;
	return fract(mod(clock,240.0) * speed + data.z);
}

float rain_field_density(vec4 data, float amount) {
	float threshold = fract(data.z * 13.7 + data.w * 0.71);
	return smoothstep(threshold,threshold + 0.08,amount);
}

vec2 rain_field_delta(vec2 point, vec4 data) {
	// Keep each complete ring inside its site, including the final 8px radius.
	vec2 center = vec2(8.0) + floor(data.xy * 16.0);
	return floor(mod(point,vec2(32.0))) - center;
}

vec3 rain_field_ripple(vec2 point, float clock, float amount) {
	if (amount <= 0.00001) { return vec3(0.0); }
	vec4 data = rain_field_drop(point);
	float density = rain_field_density(data,amount);
	if (density <= 0.001) { return vec3(0.0); }
	float age = fract(rain_field_phase(data,clock) + 0.12);
	if (age > 0.48) { return vec3(0.0); }
	float radius = 2.5 + age * 12.0;
	vec2 delta = rain_field_delta(point,data) * vec2(1.0,1.65);
	float edge = length(delta) - radius;
	float fade = (1.0 - smoothstep(0.12,0.48,age)) * density;
	// A restrained second wave follows the first impact. Both stay inside
	// this site's eight-pixel margin and share its exact landing clock.
	float primary = 1.0-step(0.65,abs(edge));
	float echo = (1.0-step(0.55,abs(edge+1.8)))*step(0.14,age)*0.32;
	float ring = max(primary,echo)*fade*(delta.y >= 0.0 ? 1.0 : 0.76);
	vec2 normal = normalize(delta + vec2(0.01)) * cos(edge * 2.8)
		* (1.0 - step(1.35,abs(edge))) * fade * 1.7;
	return vec3(ring,normal);
}
