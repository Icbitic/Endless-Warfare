// Native pigment patches joined offline, shared by ground and raised leaves.
uniform float meadow_seed = 0.0;
uniform sampler2D meadow_coordinates : filter_nearest, repeat_disable;
uniform vec3 meadow_pigment_offset = vec3(0.0);
uniform float meadow_pigment_contrast = 1.0;
uniform bool meadow_clear_palette = true;
// Quiet ground: variation comes from illumination and real blade-height
// shadow boundaries. Keep the original patch field available for comparison.
uniform bool meadow_plain = true;
// Linear-light colour ratios: cool green shade, rather than a grey/olive
// multiply over the warm sunlit meadow. Blue is retained in green shadows.
const vec3 MEADOW_SHADOW_TINT = vec3(0.34, 0.64, 1.0);

vec3 meadow_display_pigment(vec3 pigment) {
	return mix(pigment * 12.92, 1.055 * pow(max(pigment, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055,
		step(vec3(0.0031308), pigment));
}

vec3 meadow_palette_response(vec3 pigment, float lit, float visibility, float leaf_tip, float gain) {
	if (!meadow_clear_palette) {
		return contact_illumination(MEADOW_SHADOW_TINT, vec3(gain), lit, visibility);
	}
	// Ground and raised leaves share their response to skylight.
	vec3 source = meadow_display_pigment(pigment);
	vec3 sunlight = source;
	if (!meadow_plain && leaf_tip > 0.5) {
		sunlight = min(vec3(1.0), source * vec3(1.07, 1.08, 1.01) + vec3(0.006, 0.006, 0.0));
	}
	vec3 shade = source * cast_pigment(world_daylight_gain, visibility);
	vec3 selected = mix(shade, sunlight, lit);
	// Broad sky occlusion cannot dirty a whole sunlit clearing. Only close
	// root contact earns one discrete extra swatch around an attached foot.
	if (visibility < 0.78) { selected *= mix(0.88, 0.96, lit); }
	float blade_gain = meadow_plain ? 1.0 : floor(clamp(gain, 0.5, 1.5) * 8.0 + 0.5) / 8.0;
	vec3 rounded = floor(clamp(selected, vec3(0.0), vec3(1.0)) * 255.0 + 0.5) / 255.0;
	vec3 base_linear = palette_linear(pigment);
	vec3 target_linear = palette_linear(palette_source(rounded));
	return target_linear * mix(1.0, blade_gain, lit) / max(base_linear, vec3(0.0001));
}

int meadow_corner(ivec2 corner) {
	ivec2 cell = corner & ivec2(511);
	int value = ((cell.x * 251) ^ (cell.y * 241) ^ (int(meadow_seed) * 17)) & 65535;
	value = ((value ^ (value >> 7)) * 251) & 65535;
	value = ((value ^ (value >> 5)) * 241) & 65535;
	return value & 3;
}

vec3 meadow_color(vec2 point) {
	if (meadow_plain) {
		// Ground and raised leaves share one pigment. Blade height still
		// reveals the sun/shadow boundary, without marks in open sunlight.
		return palette_source(MEADOW_DAY);
	}
	ivec2 pixel = ivec2(mod(floor(point), vec2(65536.0)));
	ivec2 cell = pixel / 128;
	// Shared corner labels choose matching boundaries independently in every
	// world region. Minimum-error cuts preserve whole native pigment patches;
	// no averaging, variance boost or new intermediate colours at runtime.
	int tile = meadow_corner(cell) | (meadow_corner(cell + ivec2(1, 0)) << 2)
		| (meadow_corner(cell + ivec2(0, 1)) << 4) | (meadow_corner(cell + ivec2(1, 1)) << 6);
	ivec2 address = ivec2(tile & 15, tile >> 4) * 128 + (pixel & ivec2(127));
	ivec2 source = ivec2(floor(texelFetch(meadow_coordinates, address, 0).rg * 255.0 + 0.5));
	vec3 pigment = palette_source(texelFetch(terrain_patterns, source * 2 + (ivec2(floor(point * 2.0)) & ivec2(1)) + ivec2(0, 144), 0).rgb);
	// Calibrate the material, not the source image. Native palette rounding
	// keeps this identical to the worker's cover field and avoids new noise.
	return floor(clamp(pigment * meadow_pigment_contrast + meadow_pigment_offset, vec3(0.0), vec3(1.0)) * 255.0 + 0.5) / 255.0;
}
