#include "res://core/rendering/water_ice.gdshaderinc"

// Test a whole aquatic plant against its own freezing node. Root scatter
// ends on the bottom cell edge, so use the last texel inside the cell.
// One decision for the entire clump keeps the ice edge from slicing blades.
bool plant_under_ice(vec3 root, float signed_depth, int mode) {
	if (signed_depth == 0.0 && mode != 7) { return false; }
	if (weather_ice <= 0.00001 && (!geographic_climate || climate_sea_ice <= 0.00001)) { return false; }
	vec2 foot = presentation_point(vec2(root.x,root.z / 1.2207745888));
	vec2 node = floor((foot - vec2(0.0,0.25)) / 8.0) * 8.0 + vec2(4.0);
	float depth = signed_depth < 0.0 ? min(-signed_depth,4.0) : signed_depth;
	return water_frozen_at_depth(node, depth) > 0.5;
}

// Motion is evaluated in source texels for both the regular and batched draw.
// The root belongs to its planted cell even when the scene is rebased.
uniform bool prop_motion_enabled = true;
uniform float prop_motion_time = -1.0;

float woodland_motion_time() {
	return prop_motion_time < 0.0 ? (animation_time < 0.0 ? TIME : animation_time) : prop_motion_time;
}

// Cloth is the only deforming scenery. Keep its pole and supports fixed.
// xy moves the lighting sample at the centre, zw moves this drawn corner.
vec4 cloth_motion(int mode, vec2 address, vec2 pixel, vec2 corner, vec4 ink, float scale) {
	if (!environmental_animation || !prop_motion_enabled) { return vec4(0.0); }
	float clock = woodland_motion_time();
	vec2 across = (pixel.x + vec2(0.5, corner.x) - ink.x) / (ink.z - ink.x);
	vec2 drop = (pixel.y + vec2(0.5, corner.y) - ink.y) / (ink.w - ink.y);
	float gust = clamp(cloth_gust(address, clock), 0.0, 1.0);
	// Loaded fabric has less travel, even on the exposed end of a flag.
	gust *= (1.0 - 0.42 * weather_rain) * (1.0 - 0.60 * weather_snow_cover);
	if (mode == 13) {
		// Side-tied flags lift from the fly end. The pole, stone base
		// and ground shadow stay planted through the whole front.
		vec2 fly = smoothstep(vec2(0.5), vec2(1.05), across)
			* (1.0 - smoothstep(vec2(0.34), vec2(0.49), drop));
		vec2 lift = fly * gust * scale * (1.9 + 0.45 * sin(TAU * (mod(clock, 2.0) - across)));
		return vec4(0.0, lift.x, 0.0, lift.y);
	}
	vec2 span = smoothstep(vec2(0.25), vec2(0.40), min(across, vec2(1.0) - across));
	vec2 hem = span * smoothstep(vec2(0.36), vec2(0.78), drop);
	vec2 shift = hem * gust * scale * 1.6;
	return vec4(shift.x, 0.0, shift.y, 0.0);
}
