uniform bool island_ground_enabled = true;
uniform vec3 island_pigments[27];
uniform bool island_ground_available = false;
uniform sampler2D island_ground_field : filter_linear, repeat_disable;
uniform vec2 island_ground_origin = vec2(0.0);
const int ISLAND_GROUND_SIZE = 36;
const int ISLAND_GROUND_PIXELS = ISLAND_GROUND_SIZE * 16;

bool island_ground_compact() {
	return textureSize(island_ground_field, 0).x < ISLAND_GROUND_PIXELS;
}

ivec2 island_ground_pixel(vec2 point) {
	return clamp(ivec2(floor((point + vec2(16.0)) * 2.0)), ivec2(0), ivec2(ISLAND_GROUND_PIXELS - 1));
}

float island_ground_shelter(vec2 point) {
	if (!island_ground_available || island_ground_compact()) { return 0.0; }
	ivec2 pixel = island_ground_pixel(point);
	return texelFetch(island_ground_field,pixel,0).g;
}

vec3 island_ground_snow_field(vec2 point) {
	if (!island_ground_available || island_ground_compact()) { return vec3(1.0,0.0,0.0); }
	ivec2 pixel = island_ground_pixel(point);
	vec2 edge = texelFetch(island_ground_field,pixel,0).ba;
	float direction = round(edge.y*255.0);
	float angle = (direction-1.0)*0.7853981634;
	return vec3(1.0-edge.x,direction > 0.5 ? vec2(cos(angle),sin(angle)) : vec2(0.0));
}

vec3 island_ground_relief(vec2 point) {
	vec2 position = (floor(point) + vec2(0.5)) / 8.0 + vec2(1.5);
	// Only continuous slopes use filtering. Material IDs, lights and the
	// snow mask address exact texels in the other parts of this texture.
	vec2 size = vec2(textureSize(island_ground_field, 0));
	vec2 texel = clamp(floor(position), vec2(0.0), vec2(float(ISLAND_GROUND_SIZE - 2))) + fract(position);
	vec3 value = textureLod(island_ground_field, (texel + vec2(0.5, float(ISLAND_GROUND_PIXELS) + 0.5)) / size, 0.0).rgb;
	return vec3(value.rg * 2.0 - 1.0,value.b);
}

vec2 island_ground_slope(vec2 point) {
	return island_ground_relief(point).xy;
}

float island_ground_pooling(vec2 point) {
	if (!island_ground_available) { return 0.0; }
	// Match the fixed contour clusters used by both ground and grass coverage.
	return island_ground_relief(floor(point) + vec2(0.5)).z;
}

int island_ground_ink(vec2 point) {
	// Native categorical pixels are compiled by TerrainTransitionMasks;
	// interpolation is reserved for relief, never for material boundaries.
	ivec2 pixel = island_ground_pixel(point);
	int channel = 0;
	if (island_ground_compact()) {
		channel = pixel.x & 3;
		pixel.x >>= 2;
	}
	return int(round(texelFetch(island_ground_field, pixel, 0)[channel] * 255.0));
}

vec3 island_ground_colour(int ink) {
	int kind = ink & 31;
	if (kind >= 27) { return palette_source(island_pigments[23].rgb); }
	vec3 colour = ground_dye(island_pigments[clamp(kind,0,26)].rgb,kind,meadow_shift(world_season.z,world_season.w));
	int tone = ink >> 5;
	float gain = tone == 0 ? 1.0 : (tone == 1 ? 1.063 : 0.931);
	return palette_source(colour * gain);
}

vec3 island_ground_pigment(vec2 point, vec3 original) {
	if (!island_ground_enabled || !island_ground_available) { return original; }
	return island_ground_colour(island_ground_ink(point));
}

vec3 island_ground_normal(vec2 point) {
	vec2 field = island_ground_slope(point);
	return normalize(vec3(field.x, 1.0, field.y / 1.2207745888));
}

float island_ground_gain(vec2 point, vec3 toward) {
	if (!island_ground_enabled || !island_ground_available) { return 1.0; }
	vec3 normal = island_ground_normal(point);
	float slope = dot(normal, toward) - toward.y;
	// Low relief can occupy an entire clearing. Ease into the flats so a
	// moving sun never flips a whole hillside across a brightness threshold.
	return 1.0 + (slope < 0.0 ? -0.07 : 0.045) * smoothstep(0.01, 0.14, abs(slope));
}

float island_ground_grass(vec2 point) {
	if (!island_ground_enabled || !island_ground_available) { return 1.0; }
	int kind = island_ground_ink(point) & 31;
	return kind == 5 || kind == 6 || kind == 9 || (kind >= 11 && kind <= 15) || kind >= 19 ? 0.0 : 1.0;
}
