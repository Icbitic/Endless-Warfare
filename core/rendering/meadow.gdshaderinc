// Ground and leaves share the same world-space colour field. Colour variation
// belongs to whole meadow patches, never to individual blades or their tips.
uniform float meadow_seed = 0.0;

float meadow_hash(vec2 point) {
	return fract(sin(dot(point, vec2(127.1, 311.7))) * 43758.5453);
}

float meadow_noise(vec2 point) {
	vec2 cell = floor(point);
	vec2 t = fract(point);
	t = t * t * (3.0 - 2.0 * t);
	return mix(mix(meadow_hash(cell), meadow_hash(cell + vec2(1.0, 0.0)), t.x),
		mix(meadow_hash(cell + vec2(0.0, 1.0)), meadow_hash(cell + vec2(1.0)), t.x), t.y);
}

vec3 meadow_color(vec2 point) {
	vec2 offset = vec2(mod(meadow_seed, 251.0), mod(floor(meadow_seed / 251.0), 241.0));
	// Four-pixel colour sampling retains deliberate pixel edges at patch borders.
	vec2 pixel = floor(point / 4.0) * 4.0;
	float patch = meadow_noise(pixel / 112.0 + offset);
	vec3 color = vec3(0.439216, 0.584314, 0.227451);
	if (patch < 0.36) { color = vec3(0.415686, 0.552941, 0.215686); }
	if (patch > 0.64) { color = vec3(0.486275, 0.615686, 0.262745); }
	return color;
}
