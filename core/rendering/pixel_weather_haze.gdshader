shader_type canvas_item;
render_mode unshaded;

uniform float art_pixels_per_unit = 2.0;
uniform float distance_fade = 1.0;
uniform float haze_amount = 0.0;
uniform vec4 haze_colour : source_color = vec4(0.65,0.72,0.70,1.0);
uniform vec2 native_origin = vec2(0.0);
uniform vec2 native_size = vec2(1.0);
uniform float animation_time = -1.0;
uniform bool environmental_animation = true;
uniform vec2 cloud_direction = vec2(0.943858,0.330350);

float fog_hash(vec2 point) {
	vec3 p = fract(vec3(point.xyx) * vec3(0.1031,0.1030,0.0973));
	p += dot(p,p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

float fog_bank(vec2 point, vec2 period) {
	vec2 cell = floor(point);
	vec2 blend = fract(point);
	blend = blend * blend * (3.0 - 2.0 * blend);
	return mix(mix(fog_hash(mod(cell,period)),fog_hash(mod(cell + vec2(1.0,0.0),period)),blend.x),
		mix(fog_hash(mod(cell + vec2(0.0,1.0),period)),fog_hash(mod(cell + vec2(1.0),period)),blend.x),blend.y);
}

void fragment() {
	float clock = environmental_animation ? (animation_time < 0.0 ? TIME : animation_time) : 0.0;
	// Sample the centre of the native art pixel through camera zoom and rebase.
	vec2 point = (floor((native_origin + UV * native_size) * art_pixels_per_unit) + vec2(0.5)) / art_pixels_per_unit;
	vec2 drift = mod(point - cloud_direction * clock * 1.85,vec2(65536.0));
	// Unequal connected banks, with genuinely clear ground between them. Both
	// lattice periods divide the rebase period, so the pattern never jumps at
	// signed world addresses or the floating-origin boundary.
	vec2 warp = vec2(fog_bank(drift / 512.0,vec2(128.0)),
		fog_bank((drift + vec2(173.0,61.0)) / 512.0,vec2(128.0))) - vec2(0.5);
	vec2 shape = drift + warp * 220.0;
	// Long low banks and narrower detached wisps use the same four field
	// evaluations as before. Each axis closes over the 65536-pixel world phase.
	float broad = fog_bank(shape/vec2(512.0,128.0),vec2(128.0,512.0));
	float narrow = fog_bank((shape+vec2(53.0,117.0))/vec2(128.0,64.0),vec2(512.0,1024.0));
	float bank = broad*0.63+narrow*0.37;
	float coverage = floor(smoothstep(0.38,0.81,bank)*11.0+0.5)/11.0;
	float wisp = floor(smoothstep(0.63,0.84,narrow)*(1.0-smoothstep(0.38,0.65,broad))*3.0+0.5)/3.0;
	float thickness = max(coverage*0.52,wisp*0.15);
	vec3 ink = haze_colour.rgb*mix(0.92,1.04,coverage);
	COLOR = vec4(ink,distance_fade*haze_amount*thickness);
}
