shader_type canvas_item;
render_mode unshaded;

#include "res://core/rendering/daylight_palette.gdshaderinc"
uniform sampler2D water_noise : filter_linear_mipmap, repeat_enable;
#include "res://core/rendering/weather_surface.gdshaderinc"
#include "res://core/rendering/water_palette.gdshaderinc"
#include "res://core/rendering/water_ice.gdshaderinc"

uniform sampler2D fields : filter_linear, repeat_disable;
uniform sampler2D structures : filter_linear, repeat_disable;
uniform sampler2D architecture : filter_linear, repeat_disable;
uniform vec4 architecture_uv = vec4(1.0,1.0,0.0,0.0);
uniform float cell_pixels = 1.0;
uniform float map_span = 0.0;
uniform float layer_opacity = 1.0;
uniform vec4 exposed_edges = vec4(0.0);
uniform vec4 covered_uv = vec4(0.0);
uniform vec3 sun_colour = vec3(1.0);
uniform float sun_energy = 1.0;
uniform float ambient_fill = 1.0;
uniform vec3 toward_sun = vec3(-0.45, 0.64, -0.62);
uniform float cell_stride = 1.0;
uniform bool lighting_enabled = true;
uniform bool backdrop_only = false;
uniform float backdrop_depth = 32.0;
uniform vec2 backdrop_size_native = vec2(1.0);
uniform vec2 field_phase_native = vec2(0.0);

vec3 decode_colour(vec3 value) {
	return mix(value / 12.92, pow((value + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), value));
}

vec3 encode_colour(vec3 value) {
	return mix(value * 12.92, 1.055 * pow(max(value, vec3(0.0)), vec3(1.0 / 2.4)) - 0.055,
		step(vec3(0.0031308), value));
}

vec3 surface_radiance(vec3 pigment) {
	if (!lighting_enabled) { return pigment; }
	vec3 unit = decode_colour(pigment);
	vec3 fill = unit * SKY_FILL;
	float elevation = clamp(toward_sun.y / 0.6396883116, 0.0, 1.15);
	return encode_colour(sky_light(fill) * ambient_fill + (unit - fill) * sun_colour * sun_energy * ground_exposure(elevation, geographic_climate));
}

#include "res://core/rendering/world_climate.gdshaderinc"

// Translation of a large summary quad changes interpolation precision at
// cell and shadow boundaries. Project pixel centres from the map origin so
// the same island sample survives an integral pan across either triangle.
varying flat vec2 map_origin;
varying flat vec4 map_axes;

void vertex() {
	mat4 screen = CANVAS_MATRIX * MODEL_MATRIX;
	map_origin = screen[3].xy;
	mat2 local = inverse(mat2(screen[0].xy, screen[1].xy));
	map_axes = vec4(local[0] * TEXTURE_PIXEL_SIZE, local[1] * TEXTURE_PIXEL_SIZE);
}

void fragment() {
	vec2 map_uv = UV;
	if (TEXTURE_PIXEL_SIZE.x < 1.0) {
		map_uv = mat2(map_axes.xy, map_axes.zw) * (FRAGCOORD.xy - map_origin);
	}
	vec2 geographic_cell = geography_origin+map_uv*geography_size;
	if (all(greaterThan(map_uv,covered_uv.xy)) && all(lessThan(map_uv,covered_uv.zw))) {
		COLOR = vec4(0.0);
	} else if ((regional_chart || geographic_climate) && abs(geographic_cell.y) > WORLD_HALF_HEIGHT) {
		COLOR = vec4(chart_margin(geographic_cell),1.0);
	} else if (regional_chart) {
		vec2 chart_uv = map_uv;
		if (wrapped_band) {
			vec2 globe = geographic_cell / vec2(WORLD_CIRCUMFERENCE,2.0*WORLD_HALF_HEIGHT) + 0.5;
			globe.x = fract(globe.x);
			vec2 size = vec2(textureSize(fields,0));
			chart_uv = (globe*(size-2.0)+1.0)/size;
		}
		COLOR = vec4(world_map_climate(geographic_cell,texture(fields,chart_uv),vec3(0.0),vec2(0.0),chart_uv),1.0);
	} else if (backdrop_only) {
		// Padding follows the same water palette and live light as map pixels;
		// extending an overview must not reveal an unlit rectangular sea band.
		vec2 point = mod(field_phase_native + map_uv * backdrop_size_native,vec2(65536.0));
		COLOR = vec4(world_map_climate(geographic_cell,vec4(0.0),sea_pigment(backdrop_depth),point,map_uv),1.0);
	} else {
		vec4 field = texture(fields, map_uv);
		vec2 point = mod(field_phase_native + map_uv * vec2(textureSize(fields, 0)) * cell_stride * 8.0, vec2(65536.0));
		float depth = max(0.0, (0.5 - field.a) * 512.0);
		vec3 water = sea_pigment(depth);
		if (ocean_basins) {
			vec2 globe = geographic_cell / vec2(WORLD_CIRCUMFERENCE,2.0*WORLD_HALF_HEIGHT);
			water = chart_sea(globe,max(0.0,-texture(world_basin,map_uv).r),-180.0*globe.y);
		}
		COLOR = vec4(world_map_climate(geographic_cell,field,water,point,map_uv),1.0);
	}
	// A fast zoom can outrun even the outermost downloaded samples.
	// Soften only the exposed survey boundary over the resident atlas.
	if (any(greaterThan(exposed_edges,vec4(0.0)))) {
		vec4 gaps = vec4(map_uv,1.0-map_uv)*geography_size.xyxy*cell_pixels;
		// Grow the transition with the exposed area. The first pixel
		// over the boundary should only affect the very edge of the view.
		vec4 width = clamp(exposed_edges*cell_pixels*2.0,vec4(8.0),vec4(96.0));
		vec4 edge = mix(vec4(1.0),gaps/width,step(vec4(0.5),exposed_edges));
		COLOR.a *= smoothstep(0.0,1.0,min(min(edge.x,edge.y),min(edge.z,edge.w)));
	}
	COLOR.a *= layer_opacity;
}
