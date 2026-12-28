shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled, world_vertex_coords;
#include "res://core/rendering/rain_field.gdshaderinc"

// Signed tile origin, number of columns, world units per tile.
uniform ivec4 drop_grid = ivec4(0, 0, 1, 32);
uniform int drops_per_tile = 1;
uniform float art_pixel_size = 0.5;
uniform float precipitation_amount = 0.0;
uniform bool precipitation_snow = false;
uniform float distance_fade = 1.0;
uniform float animation_time = -1.0;
uniform bool environmental_animation = true;
uniform vec2 cloud_direction = vec2(0.943858,0.330350);
uniform float wind_strength = 1.0;
uniform vec4 precipitation_colour : source_color = vec4(0.77,0.82,0.83,1.0);
uniform bool shelter_active = false;
uniform sampler2D shelter_map : filter_linear, repeat_disable;
uniform ivec2 shelter_origin = ivec2(0);
uniform float after_dark = 0.0;
varying vec2 shelter_uv;
varying float drop_opacity;
varying flat float flake_size;
varying flat float drop_tone;

void vertex() {
	int index = INSTANCE_ID / drops_per_tile;
	ivec2 tile = ivec2(index % drop_grid.z, index / drop_grid.z);
	ivec2 address = drop_grid.xy + tile;
	vec4 drop = precipitation_snow
		? precipitation_sample(address, INSTANCE_ID % drops_per_tile, drops_per_tile)
		: rain_tile_drop(address);
	vec2 site = vec2(tile) * float(drop_grid.w);
	site += precipitation_snow ? drop.xy * float(drop_grid.w) : vec2(8.5) + floor(drop.xy * 16.0);
	float clock = environmental_animation ? mod(animation_time < 0.0 ? TIME : animation_time,240.0) : 0.0;
	// Integral cycles keep the entire snowfall loop in step with surface weather.
	float speed = (25.0+floor(drop.x*15.0))/240.0;
	float phase = precipitation_snow ? fract(clock * speed + drop.z) : rain_field_phase(drop,clock);
	float fall = precipitation_snow ? phase : min(phase / 0.88,1.0);
	float height = (1.0 - fall) * 64.0;
	vec3 root = MODEL_MATRIX[3].xyz + vec3(site.x, 0.0, site.y * 1.2207745888);
	vec2 lean = cloud_direction * wind_strength * (0.20+drop.y*0.10);
	vec3 falling = vec3(lean.x,-1.7434468,lean.y * 1.2207745888);
	vec3 point = root + vec3(-lean.x * height,height * 1.7434468,-lean.y * height * 1.2207745888);
	flake_size = 1.0+step(0.62,drop.x)+step(0.92,drop.x);
	drop_tone = 0.76+floor(drop.y*3.0)*0.12;
	if (precipitation_snow) {
		float flutter = (29.0+floor(drop.y*17.0))*TAU/240.0;
		vec2 swirl = vec2(sin(clock*flutter+drop.z*TAU),cos(clock*TAU*23.0/240.0+drop.z*31.0));
		point.xz += (cloud_direction * (64.0 - height) * wind_strength * 0.10 + swirl * (2.0 + drop.y * 3.0)) * vec2(1.0,1.2207745888);
		VERTEX = point + (INV_VIEW_MATRIX[0].xyz * (UV.x - 0.5) + INV_VIEW_MATRIX[1].xyz * (UV.y - 0.5)) * (flake_size * art_pixel_size);
	} else {
		float streak_length = 4.0+floor(drop.x*8.0);
		VERTEX = point + INV_VIEW_MATRIX[0].xyz * (UV.x - 0.5) * art_pixel_size + falling * (UV.y - 0.5) * streak_length;
	}
	// Project the whole stroke onto the same cutaway as the floor below.
	// Subtract the integer cell origin before any float conversion.
	if (shelter_active) {
		vec3 step_world = VERTEX - root;
		vec2 projected = vec2(step_world.x, step_world.z / 1.2207745888 - step_world.y * 0.5735764364);
		vec2 center = site - vec2(tile) * float(drop_grid.w);
		vec2 cell = vec2(address * (drop_grid.w / 8) - shelter_origin) + (center + projected) / 8.0;
		shelter_uv = cell / vec2(textureSize(shelter_map,0));
	}
	drop_opacity = rain_field_density(drop,precipitation_amount) * distance_fade;
	if (!precipitation_snow) { drop_opacity *= 1.0 - step(0.88,phase); }
}

void fragment() {
	if (drop_opacity < 0.001) { discard; }
	ALBEDO = precipitation_colour.rgb;
	float opacity = drop_opacity;
	if (shelter_active) {
		vec2 local_air = textureLod(shelter_map,shelter_uv,0.0).rg;
		opacity *= 1.0 - smoothstep(0.17,0.56,local_air.x);
		ALBEDO = mix(ALBEDO, vec3(1.0,0.62,0.24), after_dark * local_air.g);
	}
	if (precipitation_snow) {
		// Most flakes are single pixels. Rare foreground clumps have a crisp
		// cross silhouette, rather than a larger opaque square or a glow.
		if (flake_size > 2.5) {
			vec2 pixel = floor(UV*3.0);
			if (pixel.x != 1.0 && pixel.y != 1.0) { discard; }
		}
		ALPHA = opacity*drop_tone*(flake_size > 1.5 ? 0.94 : 0.68);
	} else {
		// A bright head, quiet middle and dim tail; independent length and
		// brightness keep a sheet of rain from reading as identical white wires.
		float stroke = UV.y > 0.78 ? 0.69 : (UV.y > 0.32 ? 0.39 : 0.17);
		ALPHA = opacity*drop_tone*stroke;
	}
}
