// Static, seeded surface detail shared by spatial terrain and the 2D fallback.
// Work in native world pixels, never screen UVs or repeating eight-pixel tiles.
uniform bool mud_detail_enabled = true;
uniform float mud_seed = 0.0;
uniform vec2 mud_sun_slope = vec2(-0.7, -0.8);

float mud_hash(vec2 point) {
	vec3 value = fract(point.xyx * vec3(0.1031, 0.1030, 0.0973));
	value += dot(value, value.yzx + 33.33);
	return fract((value.x + value.y) * value.z);
}

float mud_noise(vec2 point, float period) {
	vec2 cell = floor(point);
	vec2 t = fract(point);
	t = t * t * (3.0 - 2.0 * t);
	// Wrap lattice corners too: bounded presentation phases have no seam at
	// signed-world zero or the 65536-pixel phase boundary.
	return mix(mix(mud_hash(mod(cell, period)), mud_hash(mod(cell + vec2(1.0, 0.0), period)), t.x),
		mix(mud_hash(mod(cell + vec2(0.0, 1.0), period)), mud_hash(mod(cell + vec2(1.0), period)), t.x), t.y);
}

void mud_surface(vec2 point, vec3 base, out vec3 color, out vec3 normal) {
	vec2 offset = vec2(mod(mud_seed, 251.0), mod(floor(mud_seed / 251.0), 241.0)) * 128.0;
	vec2 pixel = floor(mod(point + offset, 65536.0));
	color = base;
	normal = vec3(0.0, 1.0, 0.0);
	// Sediment uses broken, tapered pixel strokes rather than dark noise blobs.
	// The broad field changes mark density only; quiet ground keeps its palette.
	float grouping = mud_noise(pixel / 64.0, 1024.0);
	vec2 band_cell = floor(pixel / vec2(32.0, 16.0));
	float band = mud_hash(band_cell + vec2(211.0, 137.0));
	vec2 band_anchor = band_cell * vec2(32.0, 16.0) + vec2(3.0, 6.0)
		+ floor(vec2(mud_hash(band_cell + 223.0) * 8.0, mud_hash(band_cell + 251.0) * 4.0));
	vec2 stroke = pixel - band_anchor;
	float length = 8.0 + floor(mud_hash(band_cell + 277.0) * 10.0);
	float tilt = floor(mud_hash(band_cell + 307.0) * 3.0) - 1.0;
	float row = stroke.y - floor(stroke.x / 5.0) * tilt;
	float nick = 3.0 + floor(mud_hash(band_cell + 331.0) * max(length - 6.0, 1.0));
	bool gap = stroke.x >= nick && stroke.x < nick + 2.0;
	if (band < 0.30 + grouping * 0.40 && stroke.x >= 0.0 && stroke.x < length) {
		if (row == 0.0 && stroke.x >= 2.0 && !gap) {
			color += vec3(8.0, 6.0, 4.0) / 255.0;
			normal = normalize(vec3(-tilt * 0.12, 1.0, -0.30));
		}
		if (row == 1.0 && !gap && stroke.x < length - 1.0) {
			color += vec3(4.0, 3.0, 2.0) / 255.0;
		}
		if (row == 2.0 && stroke.x >= 3.0 && stroke.x < length - 3.0 && !gap) {
			color -= vec3(4.0, 3.0, 2.0) / 255.0;
			normal = normalize(vec3(tilt * 0.12, 1.0, 0.42));
		}
	}

	// Jittered, asymmetric clusters leave plenty of quiet ground. Each mark is
	// several connected pixels rather than independent salt-and-pepper noise.
	vec2 cell = floor(pixel / 16.0);
	float choice = mud_hash(cell + vec2(19.0, 71.0));
	vec2 anchor = cell * 16.0 + vec2(3.0, 3.0) + floor(vec2(mud_hash(cell + 31.0), mud_hash(cell + 83.0)) * 7.0);
	vec2 local = pixel - anchor;
	float width = 3.0 + floor(mud_hash(cell + 113.0) * 3.0);
	float height = 2.0 + floor(mud_hash(cell + 157.0) * 2.0);
	bool stone = choice > 0.93;
	if (stone) { width = 3.0; height = 2.0; }
	float left = local.y == 0.0 ? 1.0 : 0.0;
	float right = local.y == height - 1.0 ? width - 1.0 : width;
	if ((choice < 0.35 + grouping * 0.50 || stone) && local.x >= left && local.x < right && local.y >= 0.0 && local.y < height) {
		color += (stone ? vec3(16.0, 18.0, 15.0) : vec3(9.0, 7.0, 5.0)) / 255.0;
		float nx = local.x == left ? -0.65 : (local.x == right - 1.0 ? 0.65 : 0.0);
		float nz = local.y == 0.0 ? -0.75 : (local.y == height - 1.0 ? 0.75 : 0.0);
		normal = normalize(vec3(nx, 1.0, nz / 1.2207745888));
	}
}

float mud_relief_light(vec3 normal, vec3 to_light) {
	float facing = dot(normal, to_light);
	// A few deliberate light steps retain pixel edges as the sun moves.
	return facing < 0.22 ? 0.74 : (facing < 0.48 ? 0.88 : (facing < 0.78 ? 1.0 : 1.10));
}
