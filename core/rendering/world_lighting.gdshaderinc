#include "res://core/rendering/shadow_grid.gdshaderinc"
#include "res://core/rendering/daylight_palette.gdshaderinc"
// Shared sun radiance and sky fill. Authored pigments and shadow coverage
// determine the unit-light target; colour and energy act on its direct part.
uniform float world_ambient_strength = 1.0;
uniform float world_daylight_gain = 1.0;
const vec3 WORLD_SKY_FILL = SKY_FILL;
varying vec3 world_ambient_base;
// A planar reflection has already been lit in the shared world. Composite it
// after surface lighting so sun colour and energy are not applied twice.
varying vec4 world_reflected;

vec3 world_native_linear(vec3 pigment) { return pigment; }

vec3 world_linear_to_srgb(vec3 value) {
	return mix(12.92 * value, 1.055 * pow(max(value, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055,
		step(vec3(0.0031308), value));
}

vec3 world_emission_input(vec3 linear_value) { return linear_value; }

vec3 world_composite_radiance(vec3 value) {
	if (world_reflected.a <= 0.0) { return value; }
	return mix(value, world_reflected.rgb, world_reflected.a);
}

vec3 world_ambient_emission() {
	return world_emission_input(world_composite_radiance(sky_light(world_ambient_base) * world_ambient_strength));
}

vec3 world_direct_light(vec3 unit_target, vec3 light_energy, float elevation_gain) {
	vec3 direct = max(vec3(0.0), unit_target - world_ambient_base) * light_energy / PI * elevation_gain;
	// The ambient pass already contains the reflected image. Only uncovered
	// surface contributes to direct light, including under a partial ripple.
	return direct * (1.0 - max(0.0, world_reflected.a));
}
