shader_type fog;

uniform float atmosphere_strength = 0.65;
uniform float animation_time = -1.0;
uniform bool environmental_animation = true;
uniform vec2 presentation_origin = vec2(0.0);
uniform vec2 cloud_direction = vec2(0.943858, 0.330350);
uniform float cloud_speed = 12.0;

float air_hash(vec2 p) {
	p = mod(p, vec2(256.0));
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float air_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(air_hash(cell), air_hash(cell + vec2(1.0, 0.0)), f.x),
		mix(air_hash(cell + vec2(0.0, 1.0)), air_hash(cell + vec2(1.0)), f.x), f.y);
}

void fog() {
	float clock = environmental_animation ? (animation_time < 0.0 ? TIME : animation_time) : 0.0;
	vec2 map = vec2(WORLD_POSITION.x, WORLD_POSITION.z / 1.2207745888) + presentation_origin;
	// Broad, stable air masses avoid noisy wisps. Native rendering supplies
	// the pixels; no full-image palette reduction can damage source sprites.
	float field = air_noise((map - cloud_direction * clock * cloud_speed * 0.12) / 256.0);
	float grade = floor(field * 4.0 + 0.5) / 4.0;
	float height = smoothstep(-4.0, 8.0, WORLD_POSITION.y)
		* (1.0 - smoothstep(48.0, 160.0, WORLD_POSITION.y));
	DENSITY = 0.0015 * mix(0.90, 1.0, grade) * height;
	ALBEDO = vec3(1.0);
	EMISSION = vec3(0.0);
}
