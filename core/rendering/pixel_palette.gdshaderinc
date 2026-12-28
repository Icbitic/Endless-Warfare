#include "res://core/rendering/daylight_palette.gdshaderinc"
// Authored pigment samples are sRGB. Packed mask textures cannot use the
// source_color hint; decode their pigment regions explicitly for Forward+.
vec3 palette_srgb_to_linear(vec3 color) {
	return mix(color / 12.92, pow((color + vec3(0.055)) / 1.055, vec3(2.4)), step(vec3(0.04045), color));
}

vec3 palette_source(vec3 color) { return palette_srgb_to_linear(color); }
// source_color textures and uniforms already contain linear RGB.
vec3 palette_linear(vec3 color) { return color; }
vec3 preserve_atlas_palette(vec3 color) { return color; }
