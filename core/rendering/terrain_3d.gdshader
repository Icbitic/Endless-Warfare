shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled, depth_prepass_alpha;

#include "res://core/rendering/foliage_wind.gdshaderinc"
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
uniform sampler2D water_frames : source_color, filter_nearest, repeat_disable;
uniform vec4 water_color = vec4(0.3254902, 0.4705882, 0.4352941, 1.0);
uniform bool foliage_lighting = true;
uniform int environment_debug = 0;
varying flat vec4 atlas_bounds;
varying flat vec4 motion;

vec3 preserve_atlas_palette(vec3 color) {
	if (!OUTPUT_IS_SRGB) { return color; }
	// Compatibility uses a cubic sRGB approximation before lighting, then a
	// power curve on output (Godot's gles3/shaders/tonemap_inc.glsl). Their
	// round trip loses several levels in dark bridge pixels. Invert the cubic
	// so this native-resolution pass reproduces the original 2D atlas colours.
	vec3 target = pow((color + vec3(0.055)) / 1.055, vec3(2.4));
	vec3 value = max(color, vec3(0.03));
	for (int i = 0; i < 4; i++) {
		vec3 actual = value * (value * (value * 0.305306011 + 0.682171111) + 0.012522878);
		vec3 derivative = value * (value * 0.915918033 + 1.364342222) + 0.012522878;
		value -= (actual - target) / derivative;
	}
	return max(value, vec3(0.0));
}

void vertex() {
	atlas_bounds = CUSTOM0;
	motion = CUSTOM1;
}

void fragment() {
	if (motion.w > 7.5 && motion.w < 8.5) { discard; } // Real 3D shadows.
	vec2 texel_size = 1.0 / vec2(textureSize(atlas, 0));
	vec2 safe_uv = clamp(UV, atlas_bounds.xy + texel_size * 0.5, atlas_bounds.zw - texel_size * 0.5);
	vec4 pixel = texture(atlas, safe_uv);
	if (environmental_animation && motion.w > 0.5 && motion.w < 2.5 && distance(pixel.rgb, water_color.rgb) < 0.002) {
		vec2 point = motion.xy + floor((UV - atlas_bounds.xy) / texel_size + vec2(0.001));
		float phase = mod(dot(floor(point / 64.0), vec2(3.0, 5.0)), 8.0);
		float frame = floor(mod(foliage_clock() * 4.0 + phase, 8.0));
		vec2 uv = (vec2(mod(frame, 4.0), floor(frame / 4.0)) * 64.0 + mod(point, 64.0) + 0.5) / vec2(256.0, 128.0);
		vec4 ripple = texture(water_frames, uv);
		pixel.rgb = mix(pixel.rgb, ripple.rgb, ripple.a * 0.62);
		if (motion.w > 1.5) {
			// Retain the existing one-pixel wet-edge shimmer on water texels.
			vec2 lo = atlas_bounds.xy + texel_size * 0.5;
			vec2 hi = atlas_bounds.zw - texel_size * 0.5;
			float edge = float(distance(texture(atlas, clamp(safe_uv + vec2(texel_size.x, 0.0), lo, hi)).rgb, water_color.rgb) > 0.002)
				+ float(distance(texture(atlas, clamp(safe_uv - vec2(texel_size.x, 0.0), lo, hi)).rgb, water_color.rgb) > 0.002)
				+ float(distance(texture(atlas, clamp(safe_uv + vec2(0.0, texel_size.y), lo, hi)).rgb, water_color.rgb) > 0.002)
				+ float(distance(texture(atlas, clamp(safe_uv - vec2(0.0, texel_size.y), lo, hi)).rgb, water_color.rgb) > 0.002);
			float pulse = floor(mod(foliage_clock() * 2.0 + dot(floor(point / 8.0), vec2(0.7, 0.3)), 4.0));
			float strength = pulse == 1.0 ? 0.16 : (pulse == 2.0 ? 0.08 : 0.0);
			pixel.rgb = mix(pixel.rgb, vec3(0.396, 0.545, 0.494), min(edge, 1.0) * strength);
		}
	}
	if (pixel.a < 0.001) { discard; }
	ALBEDO = preserve_atlas_palette(pixel.rgb);
	ALPHA = pixel.a;
	if (environment_debug == 1) { ALBEDO = vec3(1.0); }
	ROUGHNESS = 1.0;
}

void light() {
	float lit = foliage_lighting ? step(0.55, ATTENUATION) : 1.0;
	DIFFUSE_LIGHT = mix(vec3(0.48, 0.58, 0.62), vec3(1.0), lit);
	if (environment_debug == 1) { DIFFUSE_LIGHT = vec3(1.0 - lit); }
}
