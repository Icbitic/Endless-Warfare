vec3 preserve_atlas_palette(vec3 color) {
	if (!OUTPUT_IS_SRGB) { return color; }
	// Invert Compatibility's approximate sRGB conversion so the 3D pass keeps
	// the native palette, including the dark pixels in authored bridge art.
	vec3 target = pow((color + vec3(0.055)) / 1.055, vec3(2.4));
	vec3 value = max(color, vec3(0.03));
	for (int i = 0; i < 4; i++) {
		vec3 actual = value * (value * (value * 0.305306011 + 0.682171111) + 0.012522878);
		vec3 derivative = value * (value * 0.915918033 + 1.364342222) + 0.012522878;
		value -= (actual - target) / derivative;
	}
	return max(value, vec3(0.0));
}
