shader_type spatial;
render_mode cull_disabled, specular_disabled, ambient_light_disabled;

#include "res://core/rendering/foliage_wind.gdshaderinc"
#include "res://core/rendering/pixel_palette.gdshaderinc"
#include "res://core/rendering/terrain_patterns.gdshaderinc"
#include "res://core/rendering/settlement_surface.gdshaderinc"
#include "res://core/rendering/object_light.gdshaderinc"
#include "res://core/rendering/contact_occlusion.gdshaderinc"
#include "res://core/rendering/meadow.gdshaderinc"
#include "res://core/rendering/island_ground.gdshaderinc"
#include "res://core/rendering/interior_light.gdshaderinc"
#include "res://core/rendering/mud_surface.gdshaderinc"
#include "res://core/rendering/water_surface.gdshaderinc"
uniform sampler2D atlas : source_color, filter_nearest, repeat_disable;
uniform sampler2D terrain_surface_mask : filter_nearest, repeat_disable;
uniform sampler2D surface_atlas : filter_nearest, repeat_disable;
uniform sampler2D water_reflection_texture : source_color, filter_linear, repeat_disable;
uniform vec2 water_reflection_scale = vec2(1.0);
uniform vec2 ground_extent = vec2(0.5);
uniform vec3 water_key_linear;
uniform bool foliage_lighting = true;
uniform int environment_debug = 0;
uniform bool meadow_enabled = true;
uniform vec3 object_sun = vec3(-0.447, 0.639, -0.624);
uniform bool water_backdrop = false;
uniform float water_backdrop_extent = 0.0;
uniform vec4 water_backdrop_rect = vec4(0.0);
varying flat vec4 atlas_bounds;
varying flat vec4 motion;
varying vec2 scene_point;
varying vec2 local_point;
varying float mud_relief;
varying float meadow_receiver;
varying float object_surface;
varying vec3 object_pigment;
varying float ambient_visibility;
varying float island_receiver;
varying float water_data_view;
varying vec2 ground_cover; // Snow and puddle coverage.
varying vec3 window_light;
// RGB is the directional part of the surface sparkle, A is the fraction
// of body colour supplied by the sky. Both are zero on dry land and ice.
varying vec4 water_light;

vec4 sample_water_reflection(vec2 screen_uv) {
	if (water_detail <= 0.0) { return vec4(0.0); }
	vec2 uv = (vec2(screen_uv.x, 1.0 - screen_uv.y) - 0.5) * water_reflection_scale + 0.5;
	if (any(lessThan(uv, vec2(0.0))) || any(greaterThan(uv, vec2(1.0)))) { return vec4(0.0); }
	vec4 sample_color = texture(water_reflection_texture, uv);
	// The transparent black mirror lets the sampler reconstruct coverage and
	// colour together without a white fringe or hard 2-by-2 reflection blocks.
	return vec4(sample_color.rgb / max(sample_color.a, 0.01), sample_color.a * water_detail);
}

// Snow settles on the outward lip of the cutaway wall. A continuing
// beam has no end here, and an adjoining floor is under the eaves.
vec3 wall_snow(vec3 ink, ivec2 p, int joined, vec2 point) {
	int north = (joined & 2) == 0 ? p.y - 2 : 16;
	int west = (joined & 8) == 0 ? p.x - 3 : 16;
	int east = (joined & 32) == 0 ? 12 - p.x : 16;
	int south = (joined & 128) == 0 ? 9 - p.y : 16;
	int depth = min(min(north,south),min(west,east));
	if (depth < 0 || depth > 5) { return ink; }
	// Keep the painted outer rail. Vary width along the masonry, including
	// across chunk edges. Both frequencies wrap at the world seam.
	vec2 pos = weather_texel_centre(point);
	float drift = weather_field(pos * 0.1875,256.0) * 4.5 + weather_field(pos * 0.5,256.0) * 1.75;
	float edge = drift + weather_snow_cover * 2.45 - 1.34 - float(depth);
	float cover = smoothstep(0.08,0.47,weather_snow_cover) * smoothstep(0.0,0.45,edge);
	bool top_edge = depth == north || depth == west;
	vec3 cap = weather_snow_ink(top_edge ? 1.0 : 0.5);
	if ((depth == 0 && !top_edge) || (depth > 0 && edge < 0.94)) {
		cap = vec3(0.43,0.57,0.68);
	}
	return mix(ink,cap,0.96 * cover);
}

void vertex() {
	atlas_bounds = CUSTOM0;
	motion = CUSTOM1;
	vec3 point = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	scene_point = vec2(point.x,point.z / 1.2207745888);
	local_point = vec2(VERTEX.x, VERTEX.z / 1.2207745888);
	// The tiny height of a paving layer only orders the paint. Move it
	// along the camera ray so its edge still meets the ground at exactly
	// the same sample. Upright fences already project from their foot.
	if (motion.w != 6.0) { VERTEX.z += VERTEX.y * (1.2207745888 / 1.7434467956); }
}

void fragment() {
	// The camera reuses its larger target between zoom steps. Skip terrain
	// lighting and wave work outside the portion the display can sample.
	if (any(greaterThan(abs(SCREEN_UV - vec2(0.5)), ground_extent))) { discard; }
	// Interpolate across a wrap before folding, including for weather fields.
	vec2 world_point = presentation_point(scene_point);
	// Sample sunlight on the planks, leaving the water under them at
	// sea level. The offset follows the camera ray and never moves paint.
	vec3 probe = VERTEX;
	if (motion.w == 12.0) {
		probe += mat3(VIEW_MATRIX) * vec3(0.0, motion.z, motion.z * (1.2207745888 / 1.7434467956));
	}
	LIGHT_VERTEX = shadow_probe(probe, VIEW_MATRIX, INV_VIEW_MATRIX);
	vec2 backdrop_point = water_backdrop_rect.xy+UV2*water_backdrop_rect.zw;
	if (water_backdrop && all(greaterThanEqual(backdrop_point,vec2(0.0))) && all(lessThan(backdrop_point,vec2(water_backdrop_extent)))) { discard; }
	world_reflected = vec4(0.0);
	water_data_view = 0.0;
	water_light = vec4(0.0);
	ground_cover = vec2(0.0);
	vec2 texel_size = 1.0 / vec2(textureSize(atlas, 0));
	vec2 safe_uv = clamp(UV, atlas_bounds.xy + texel_size * 0.5, atlas_bounds.zw - texel_size * 0.5);
	// A merged interior spans several cells, but mud and waves still
	// address the original world pixel at each fragment.
	vec2 tile_pixel = floor(motion.z < 0.0 ? local_point * 2.0 : (safe_uv - atlas_bounds.xy) / texel_size);
	// A clipped half-tile can start in the preceding period. Wrap the
	// addressed texel, so a merged quad has exactly the same noise phase.
	vec2 tile_point = mod(motion.xy + tile_pixel * 0.5, vec2(65536.0));
	vec2 shore_bend = vec2(0.0);
	if (island_ground_enabled && motion.w == 2.0) {
		// Only dual-grid shore tiles. Follow the bank in native texels so
		// the soil face, snow lip and water key all share one pixel contour.
		vec2 cell = tile_pixel + vec2(0.5);
		vec2 phase = vec2(285.0, 12.0) / 65536.0;
		vec2 bend = vec2(texture(water_noise, tile_point * phase.yx).g, texture(water_noise, tile_point * phase + vec2(0.47, 0.12)).g) - vec2(0.5);
		vec2 side = round((atlas_bounds.zw - atlas_bounds.xy) / texel_size);
		vec2 margin = min(cell, side - cell);
		vec2 shift = round(clamp(bend * 8.50, vec2(-2.0), vec2(2.0)) * smoothstep(vec2(0.5),vec2(4.5),margin));
		safe_uv = atlas_bounds.xy + (cell + shift) * texel_size;
		shore_bend = shift * 0.5;
		// The visible south-facing step has a little more height than
		// the far rim. Stretch just the inland face of the authored bank.
		vec2 foot = cell + shift;
		float climb = min(2.0, min(floor(foot.y), floor((7.5 - foot.y) * 0.5)));
		if (climb > 0.0) {
			vec2 below = safe_uv + vec2(0.0, climb * texel_size.y);
			vec4 lip = texture(terrain_surface_mask, below);
			if (lip.a > 0.001 && lip.a < 0.01) { safe_uv = below; }
		}
	}
	vec4 pixel = texture(atlas, safe_uv);
	int tread = 0;
	if (motion.w == 9.0 && motion.z > 0.5) {
		pixel = settlement_lane(local_point, motion, tread);
	}
	// Terrain, lanes and fittings use cutout coverage. Keep the surviving
	// texels on the opaque path, including the sill where a wall meets the floor.
	if (pixel.a < 0.001) {
		if (motion.w != 7.0 ||
				!wall_lining(ivec2(floor((safe_uv - atlas_bounds.xy) / texel_size)), int(motion.x), int(motion.y))) { discard; }
		pixel = vec4(palette_source(vec3(0.325, 0.333, 0.318)), 1.0);
	}
	float fitting_height = 0.0;
	float fitting_up = 1.0;
	vec3 room_radiance = vec3(0.0);
	window_light = vec3(0.0);
	if (motion.z > 0.5 && (motion.w == 7.0 || motion.w == 10.0)) {
		vec4 relief;
		pixel.rgb = settlement_surface(pixel.rgb, local_point, motion, relief);
		vec3 normal = vec3(0.0, 1.0, 0.0);
		float sun_tone = 1.0;
		if (relief.a > 0.0 && foliage_lighting) {
			// Reconstruct the surface under this fixed map texel. Only the
			// lighting probe moves in depth. Camera zoom cannot move the art.
			float rise = relief.a * 8.0;
			fitting_height = rise * 1.7434468;
			vec3 offset = vec3(0.0, fitting_height, rise * 1.2207746);
			normal = normalize(relief.rgb * 2.0 - 1.0);
			fitting_up = normal.y;
			vec3 sun = normalize(object_sun);
			LIGHT_VERTEX = shadow_probe(VERTEX + mat3(VIEW_MATRIX) * (offset + sun * 0.24), VIEW_MATRIX, INV_VIEW_MATRIX);
			sun_tone = 0.70 + 0.48 * max(0.0, dot(normal, sun));
		}
		bool sash = false;
		if (foliage_lighting && island_ground_available) {
			room_radiance = room_light(local_point, normal, relief.a * 16.0, pixel.rgb, motion.w == 7.0 ? int(motion.y) : -1);
			window_light = room_daylight(local_point, normal, relief.a * 16.0, object_sun, motion.w == 7.0, int(motion.z) - 7,
				max(weather_rain,weather_snow), pixel.rgb, room_radiance, sash);
		}
		if (motion.w == 7.0 && !sash && weather_snow_cover > 0.08 && environment_debug == 0 && water_data_view < 0.5) {
			ivec2 cell = ivec2(floor(local_point * 2.0)) & ivec2(15);
			pixel.rgb = wall_snow(pixel.rgb,cell,int(motion.x) | int(motion.y),world_point);
		}
		// Sun-facing relief must not modulate the independent room light.
		pixel.rgb *= sun_tone;
	}
	vec4 object_geometry = texture(surface_atlas, safe_uv);
	object_surface = object_geometry.a;
	if (object_surface > 0.5) { NORMAL = normalize((VIEW_MATRIX * vec4(object_geometry.rgb * 2.0 - 1.0, 0.0)).xyz); }
	vec4 surface = texture(terrain_surface_mask, safe_uv);
	mud_relief = 0.0;
	meadow_receiver = 0.0;
	island_receiver = 0.0;
	bool habitat_surface = island_ground_enabled && island_ground_available && motion.w < 3.5
		&& (surface.r > 0.5 || surface.g > 0.1) && surface.a < 0.01;
	// Habitat paint supplies the base pigment. The original mud pixel pattern
	// is applied afterwards; bank faces retain their authored treatment.
	if (mud_detail_enabled && motion.w < 3.5 && surface.g > 0.5 && !habitat_surface) {
		vec2 point = tile_point;
		vec3 normal;
		mud_surface(point, pixel.rgb, pixel.rgb, normal);
		mud_relief = float(length(normal.xz) > 0.001);
		NORMAL = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
	}
	if (!habitat_surface && meadow_enabled && motion.w < 3.5 && surface.r > 0.5) {
		// Replace the old grass speckles only while the meadow is active. The
		// compiled mask protects shoreline, mud, rocks and every overlay texel.
		pixel.rgb = meadow_color(world_point);
		meadow_receiver = 1.0;
	}
	bool bank_face = motion.w < 3.5 && surface.a > 0.001 && surface.a < 0.01;
	int ink = (habitat_surface || (motion.w == 2.0 && island_ground_available && island_ground_enabled)) ? island_ground_ink(local_point) : 0;
	// The upper three bits describe distance from the spring's bank.
	int kind = ink & 31;
	float spring = (kind >= 23 && kind <= 25) ? 0.25 + float(ink >> 5) : 0.0;
	if (kind >= 27) { spring = 6.25; }
	if (spring > 0.0) { bank_face = false; }
	if (habitat_surface) {
		// Soil remains authoritative mud, with wet meadow at its grassy edges,
		// canopy litter beneath trees and small bare patches near pond banks.
		pixel.rgb = island_ground_colour(ink);
		meadow_receiver = 1.0;
		island_receiver = 1.0;
		if (mud_detail_enabled) {
			bool bare_soil = surface.g > 0.5 && (kind == 3 || kind == 10);
			if (bare_soil) {
				// Keep the original strokes, clods and contrast at native scale.
				// Atlas border accents remain covered by the habitat base paint.
				vec2 point = tile_point;
				vec3 normal;
				mud_surface(point,pixel.rgb,pixel.rgb,normal);
				mud_relief = float(length(normal.xz) > 0.001);
				NORMAL = normalize((VIEW_MATRIX * vec4(normal,0.0)).xyz);
			}
		}
	}
	// Two tones below a thin highlight describe the dry top of a bank.
	// The same atlas address carries the meadow, snow and cliff contours.
	float lip = habitat_surface ? round(surface.b * 255.0 / 16.0) : 0.0;
	if (lip > 0.5) {
		pixel.rgb *= lip > 2.5 ? vec3(0.67,0.73,0.74) : (lip > 1.5 ? vec3(0.91,0.94,0.93) : vec3(1.09,1.07,1.03));
	}
	bool beach = motion.w < 3.5 && surface.b > 0.25;
	float receiver = motion.w < 3.5 ? floor(surface.a * 3.0 + 0.5) : 0.0;
	bool sea = spring > 0.0 || (motion.w > 0.5 && motion.w < 2.5 && distance(pixel.rgb, water_key_linear) < 0.002);
	// Only the walkable planks collect snow. Leave the edges, fascia and
	// pilings visible, including where the support crosses a chunk seam.
	float across = dot(tile_pixel, motion.xy);
	bool deck = motion.w == 12.0 && across >= 1.0 && across <= 13.0;
	bool rain_receiver = motion.w < 3.5 || (motion.w > 8.5 && motion.w < 10.5) || deck;
	float water_coverage = 0.0;
	// Steep faces retain their authored height. Only compiled gentle receivers
	// accept wash; all materials use the same pixel optics and wetness history.
	if (water_effects && (sea || beach || receiver > 0.5)) {
		vec2 point = tile_point;
		if (water_backdrop) { point = mod(floor(backdrop_point * 2.0) * 0.5,vec2(65536.0)); }
		float reflection_amount;
		// The authored water palette and its optical mixes use display RGB.
		// Decode the finished pigment once for the active renderer, just like
		// the meadow; source_color has already decoded the incoming atlas.
		// The low-bank profile stores the inland fraction in sixteenths.
		float rim_depth = round(surface.g * 255.0) / 16.0;
		vec3 surface_colour = water_surface(point, water_field_uv(local_point), shore_bend, meadow_display_pigment(pixel.rgb),
			receiver, float(beach), rim_depth, spring, object_sun, water_light, reflection_amount, water_coverage);
		pixel.rgb = palette_source(surface_colour);
		if (any(greaterThan(water_light.rgb, vec3(0.0)))) {
			water_light.rgb = pixel.rgb - palette_source(surface_colour - water_light.rgb);
		}
		if (kind == 25 && environment_debug == 0 && weather_ice < 0.3) {
			pixel.rgb *= vec3(0.69,0.83,0.84);
		}
		if (kind == 24 && environment_debug == 0 && weather_ice < 0.3) {
			float pulse = smoothstep(0.05,1.0,sin(water_clock() * TAU * 76.0 / 240.0 - dot(tile_point,vec2(0.104,0.892))));
			pixel.rgb = mix(pixel.rgb,island_ground_colour(24),0.10 + pulse*0.69);
		}
		if (kind >= 27 && weather_ice < 0.3 && water_detail > 0.0 && environment_debug == 0) {
			// Compress the spacing through the narrows and let the second
			// glint pass more softly. The clock and both phases close together.
			float path = float((kind - 27) * 8 + (ink >> 5));
			float beat = water_clock() * (97.0/240.0);
			float phase = fract(beat - path / 36.0);
			float crest = 1.0 - smoothstep(0.006,0.047,abs(phase - 0.31));
			float wake = 1.0 - smoothstep(0.005,0.036,abs(phase - 0.78));
			float strength = 0.56 + 0.14*sin(beat*TAU + 0.4);
			pixel.rgb = mix(pixel.rgb,island_ground_colour(24),strength * (crest + 0.44 * wake));
		}
		water_data_view = float(water_coverage_debug || water_wave_debug || water_coast_debug || water_bed_debug);
		if (water_reflections && environment_debug == 0 && reflection_amount > 0.0) {
			vec4 reflection = sample_water_reflection(SCREEN_UV);
			// Leave the water tint in the lit surface. Mixing raw pigment
			// into the mirror would make it glow in complete darkness.
			world_reflected = vec4(reflection.rgb, reflection.a * reflection_amount * 0.76);
		}
	}
	ambient_visibility = 1.0;
	if (ambient_occlusion && foliage_lighting && environment_debug == 0 && object_surface < 0.5) {
		ambient_visibility = contact_visibility(local_point, fitting_height);
		// Room light needs a clear path both to the surrounding surfaces
		// and back to the floor. Reuse the world-space contact footprint.
		if (motion.w == 10.0 && fitting_height == 0.0) {
			room_radiance *= ambient_visibility;
		}
	}
	float rain_exposure = 0.0;
	float roof_splash = 0.0;
	float wet_ground = 0.0;
	vec2 wet_shift = vec2(0.0);
	if (bank_face && island_ground_enabled) {
		// Separate the warm cut face from the cooler lichen lip and pool heel.
		float tone = smoothstep(0.027,0.215,pixel.g);
		vec3 stone = mix(vec3(0.360,0.288,0.232),vec3(0.758,0.568,0.380),tone);
		vec2 seaward = texture(water_coast, water_field_uv(local_point)).rg * 2.0 - 1.0;
		float light = clamp(dot(seaward, object_sun.xz),-1.0,1.0);
		if (tone > 0.91) { stone = vec3(0.570,0.562,0.339); }
		if (abs(pixel.g - 0.122) < 0.005) { stone = vec3(0.31,0.31,0.260); }
		pixel.rgb = palette_source(stone) * (0.99 + 0.28 * light);
	}
	bool snow_receiver = rain_receiver && !bank_face && water_coverage < 0.5 && (water_effects || !sea);
	if (weather_rain > 0.00001 && !sea && rain_receiver && environment_debug == 0 && water_data_view < 0.5) {
		vec3 roof = island_roof_field(local_point);
		float surface_exposure = 1.0 - roof.x;
		wet_ground = weather_rain * surface_exposure;
		rain_exposure = surface_exposure * step(0.95,ambient_visibility);
		float hard_surface = max(float(motion.w > 8.5),float(object_surface > 0.5));
		vec3 rain_ground = pixel.rgb;
		pixel.rgb = weather_wet_pigment(world_point,rain_ground,surface_exposure,hard_surface);
		if (!bank_face && roof.y > 0.0) {
			vec2 eave = weather_eave(world_point,roof,water_clock());
			pixel.rgb *= 1.0 - eave.x * 0.12;
			roof_splash = eave.y * ambient_visibility;
		}
		bool flat_receiver = surface.r > 0.5 || surface.g > 0.5 || beach || hard_surface > 0.5;
		vec2 bank_normal = vec2(0.0);
		vec4 puddle = vec4(0.0);
		if (flat_receiver && !deck && (surface.a < 0.01 || beach) && water_effects) {
			float receptivity = island_ground_pooling(local_point);
			puddle = weather_puddle(world_point,surface_exposure,receptivity,bank_normal);
		}
		pixel.rgb *= 1.0 - puddle.w * (0.10 + hard_surface * 0.035);
		if (puddle.x > 0.0) {
			ground_cover.y = puddle.x;
			float clock = water_clock();
			// Roofs stop rain. Tree cover attenuates it rather than suppressing
			// every ring anywhere contact shade happens to be a little darker.
			float through_canopy = surface_exposure * mix(0.40,1.0,ambient_visibility);
			vec3 ring = rain_field_ripple(world_point,clock,weather_rain * through_canopy);
			vec2 flow = texture(water_noise,floor(world_point) / 256.0 + vec2(clock,-clock) / 240.0).rg;
			float wave = sin(floor(world_point.y) * TAU / 32.0 + clock * TAU * 0.8);
			vec2 displacement = (flow - vec2(0.5)) * vec2(0.8,0.6)
				+ vec2(wave * 0.40,0.0) + ring.yz * vec2(0.90,0.45);
			vec2 distortion = round(displacement);
			wet_shift = distortion / 16.0;
			// Refract the original ground pigment, not the composited screen or
			// a feedback copy of the water. Authored cell edges remain protected.
			vec2 refract_uv = clamp(safe_uv + distortion * texel_size,atlas_bounds.xy + texel_size * 0.5,atlas_bounds.zw - texel_size * 0.5);
			// Most offsets round to zero. In those pixels the source is already
			// wet. The beach and settlement colours belong to a second atlas,
			// so keep their ink anchored beneath the moving reflected image.
			vec3 refracted = pixel.rgb;
			if (any(notEqual(distortion, vec2(0.0))) && !beach && !(motion.w >= 9.0 && motion.z > 0.5)) {
				if (habitat_surface) {
					refracted = island_ground_pigment(local_point + distortion, rain_ground);
				} else if (meadow_enabled && surface.r > 0.5) {
					refracted = meadow_color(world_point + distortion);
				} else {
					refracted = texture(atlas, refract_uv).rgb;
				}
				refracted = weather_wet_pigment(world_point + distortion, refracted, surface_exposure, hard_surface);
			}
			vec3 ground = meadow_display_pigment(refracted);
			// Light the refracted ground normally. Sky and mirrored scenery are
			// already radiance and must not be dimmed again as blue floor paint.
			pixel.rgb = palette_source(ground * mix(vec3(0.97,0.98,0.95),vec3(0.80,0.90,0.89),puddle.z));
			float cloud = texture(water_noise,floor(world_point) / 512.0 + vec2(clock,-clock) / 240.0).g;
			float sky_band = floor(smoothstep(0.25,0.75,cloud) * 3.0) / 3.0;
			vec3 sky = palette_srgb_to_linear(mix(vec3(0.45,0.57,0.60),vec3(0.56,0.67,0.69),sky_band) * weather_light);
			// Canopy occludes part of the sky hemisphere, independently of the
			// direct sun shadow. Open puddles retain a brighter reflected sky.
			sky *= mix(0.55,1.0,ambient_visibility);
			vec3 reflected = sky;
			if (water_reflections) {
				vec4 reflection = sample_water_reflection(SCREEN_UV);
				// Borrow the pool's sky colour so mirrored foliage reads through
				// the surface without stamping a second opaque tree onto it.
				vec3 scenery = mix(reflection.rgb, sky, 0.25);
				reflected = mix(sky, scenery, reflection.a * (1.0 - ring.x * 0.24));
			}
			// Trace the outer one-pixel half of each 2px contour cluster. Short
			// broken marks avoid broad highlight blocks without changing the pool.
			// Lips and rings remain above both sky and scenery reflections.
			float bank_light = smoothstep(-0.2,0.65,dot(bank_normal,normalize(object_sun.xz + vec2(0.00001))));
			vec2 rim_pixel = weather_texel_centre(world_point);
			vec2 contour_pixel = floor(world_point) + vec2(0.5);
			float rim_edge = step(0.00001,dot(rim_pixel - contour_pixel,bank_normal));
			float rim_clusters = step(0.45,weather_hash(floor(rim_pixel / 2.0) + vec2(47.0,19.0)));
			float rim = puddle.y * rim_edge * mix(0.15,1.0,bank_light) * rim_clusters * step(0.35,flow.r);
			reflected = mix(reflected,palette_srgb_to_linear(vec3(0.74,0.82,0.77) * weather_light),rim * 0.72);
			reflected = mix(reflected,palette_srgb_to_linear(weather_light * 0.97),ring.x * 0.72);
			world_reflected = vec4(reflected,puddle.x * max(0.08 + puddle.z * 0.51,rim * 0.55));
		}
	}
	if (weather_snow_cover > 0.00001 && snow_receiver && environment_debug == 0 && water_data_view < 0.5) {
		// Shore quads contain both land and water. Only the exposed bank takes
		// ground snow; original palette colours cannot classify the wet edge.
		// The water pass owns snow on actual frozen pixels.
		// Ambient shade tints accumulated snow; it is not a snowfall blocker.
		// Only the actual roof shelter removes it from the exposed ground.
		vec2 top = vec2(0.0, fitting_height * 0.5735764);
		vec3 shelter = island_ground_snow_field(local_point + top);
		vec4 snow_surface = weather_ground_snow(world_point + top,shelter,object_sun.xz);
		float snow = snow_surface.a * (1.0 - water_coverage);
		if (deck) {
			// Worn board edges remain visible through a dusting.
			snow_surface.rgb = weather_snow_tone(world_linear_to_srgb(pixel.rgb), 1.0);
		} else if (fitting_height > 0.0 && snow > 0.0) {
			// Use the relief seen by the light so snow sits on a table's
			// horizontal surface and leaves the legs clear.
			vec3 paint = world_linear_to_srgb(pixel.rgb);
			float value = dot(pixel.rgb, vec3(0.21,0.72,0.07));
			snow *= smoothstep(0.44,0.93,fitting_up) * mix(0.12,0.96,smoothstep(0.015,0.18,value));
			snow_surface.rgb = weather_snow_tone(paint,fitting_up);
		} else {
			// Keep hardpan and worn cobbles pressed between lighter shoulders.
			bool road = motion.w == 9.0 || (kind >= 13 && kind <= 15);
			float packed = road ? 0.87 : (kind == 6 ? 0.24 : 0.0);
			if (tread > 0) {
				// The lane atlas supplies the raised rim and broken crust at turns.
				packed = tread <= 2 ? 0.05 : (tread == 3 ? 0.49 : 1.0);
				if (tread >= 5) { packed = tread == 5 ? 0.67 : 0.49; }
			}
			snow_surface.rgb -= vec3(0.118, 0.091, 0.064) * packed;
			if (lip > 0.5) {
				snow_surface.rgb -= vec3(0.15,0.105,0.065) * (lip > 2.5 ? 1.0 : (lip > 1.5 ? 0.43 : -0.18));
			}
		}
		ground_cover.x = snow;
		// Only grass protected by a broken roof survives the blanket.
		// Cool the bare sod to winter straw without flattening its texture.
		if (motion.w < 3.5 && shelter.x < 1.0 && snow < 1.0) {
			float luminance = dot(pixel.rgb,vec3(0.24,0.64,0.12));
			vec3 straw = vec3(1.02,0.98,0.93) * luminance;
			pixel.rgb = mix(pixel.rgb,straw,0.92 * smoothstep(0.0,0.4,weather_snow_cover));
		}
		// As the blanket deepens it fills the thin contact crevice at each
		// stone and plant. Larger cast shadows still follow the actual sun.
		ambient_visibility = mix(ambient_visibility, 1.0, snow * smoothstep(0.10, 0.8, weather_snow_cover) * 0.48);
		// The blue foot of a drift is shaded by the slope. Its exposed
		// cap reflects diffuse sky, including when the roof hides the sun.
		float cap = floor(smoothstep(0.38,0.95,shelter.x) * 3.0 + 0.5);
		pixel.rgb = mix(pixel.rgb, palette_source(snow_surface.rgb) * (0.90 + 0.041 * cap), snow);
		// Direct sky through a break in the roof takes the place of
		// window light. The same snow continues over soil and planking.
		window_light *= 1.0 - snow * smoothstep(0.14,0.83,shelter.x);
	}
	if (bank_face && weather_ice > 0.0 && weather_snow_cover > 0.0 && water_effects && environment_debug == 0 && water_data_view < 0.5) {
		// Rime follows freezing shallows. The bank keeps its painted steps
		// above the ice, with a cooler, darker foot below the cap.
		float frost = smoothstep(0.0, 0.13, water_ice_margin(tile_point, 0.0))
			* smoothstep(0.03, 0.45, weather_snow_cover);
		float step_tone = smoothstep(0.025, 0.215, pixel.g);
		vec3 ledge = mix(vec3(0.47,0.57,0.63),vec3(0.70,0.78,0.81),step_tone);
		pixel.rgb = mix(pixel.rgb, palette_source(ledge),frost);
	}
	if (street_lights && foliage_lighting && world_twilight.w > 0.0 && environment_debug == 0 &&
			!sea && (motion.w < 3.5 || motion.w == 9.0)) {
		room_radiance = street_light(local_point, pixel.rgb, wet_ground, ground_cover.y, wet_shift);
	}
	// Posts and rails receive light from the upper hemisphere, even when
	// the sun is down. The upper rail shelters the lower one. Only the exposed
	// edge in the top half of each upright fence tile can collect snow.
	bool timber = motion.w == 6.0 && object_surface > 0.5;
	if (timber) {
		bool exposed = tile_pixel.y > 0.0 && tile_pixel.y < 8.0
			&& texture(atlas, safe_uv - vec2(0.0, texel_size.y)).a < 0.5;
		if (exposed && environment_debug == 0 && weather_snow_cover > 0.00001) {
			ground_cover.x = weather_snow_mask(1.0, 1.0);
			pixel.rgb = mix(pixel.rgb, palette_source(vec3(0.84, 0.90, 0.93)), ground_cover.x);
		}
		float sky = exposed ? 1.30 : mix(0.40, 0.89, smoothstep(0.68, 0.94, object_geometry.g));
		world_ambient_base = pixel.rgb * WORLD_SKY_FILL * mix(sky, 1.0, ground_cover.x);
	} else {
		world_ambient_base = world_native_linear(pixel.rgb - water_light.rgb) * WORLD_SKY_FILL * ambient_visibility;
	}
	ALBEDO = preserve_atlas_palette(pixel.rgb);
	object_pigment = pixel.rgb;
	if (environment_debug == 0) {
		ALBEDO = vec3(1.0);
		EMISSION = foliage_lighting ? world_ambient_emission() + world_emission_input(room_radiance * ambient_visibility)
			: world_emission_input(world_composite_radiance(world_native_linear(pixel.rgb)));
	}
	if (environment_debug == 1) { ALBEDO = vec3(1.0); }
	if (water_data_view > 0.5) {
		// Diagnostic channels are data, not authored pigments. Keep zero exactly
		// black on both renderers and exclude sun, shadow and reflection colour.
		ALBEDO = vec3(0.0);
		EMISSION = world_emission_input(palette_linear(pixel.rgb));
	}
	if (weather_rain > 0.00001 && !sea && rain_receiver && environment_debug == 0 && water_data_view < 0.5) {
		float impact = max(roof_splash,weather_impact(world_point,rain_exposure,water_clock()));
		EMISSION += world_emission_input(palette_srgb_to_linear(vec3(0.27,0.32,0.32) * weather_light) * impact);
	}
	ROUGHNESS = 1.0;
}

void light() {
	if (water_data_view > 0.5 || (!foliage_lighting && environment_debug == 0)) { DIFFUSE_LIGHT = vec3(0.0); } else {
	// A raised fitting has one coverage decision per authored pixel.
	bool fitting = motion.w == 10.0 && motion.y >= 256.0;
	float sun = foliage_lighting ? (fitting ? step(0.5, ATTENUATION) : ground_shadow_light(ATTENUATION)) : 1.0;
	float lit = mix(sun * (1.0 - window_light.z), 1.0, water_light.a);
	// Meadow shadows use one coherent native-pixel coverage decision. Raised
	// blades keep independent height-aware lookup and supply the fine fringe.
	DIFFUSE_LIGHT = contact_illumination(meadow_receiver > 0.5 ? MEADOW_SHADOW_TINT : vec3(0.60, 0.67, 0.75), vec3(1.0), lit, ambient_visibility);
	if (meadow_receiver > 0.5 && environment_debug == 0) {
		DIFFUSE_LIGHT = meadow_palette_response(object_pigment, lit, ambient_visibility, 0.0, 1.0);
	}
	float terrain_gain = 1.0;
	if (island_receiver > 0.5 && environment_debug == 0) {
		// Packed snow rounds the small relief that shades bare soil. Keep the
		// bank geometry and actual cast shadows while the drift carries the tone.
		float relief = 1.0 - ground_cover.x * climate_snow_drift * float(geographic_climate) * 0.70;
		terrain_gain = mix(1.0, island_ground_gain(local_point, normalize(object_sun)), lit * relief);
		DIFFUSE_LIGHT *= terrain_gain;
	}
	if (ground_cover.y > 0.0 && environment_debug == 0) {
		DIFFUSE_LIGHT = mix(DIFFUSE_LIGHT,contact_illumination(vec3(0.52,0.61,0.68),vec3(1.0),lit,ambient_visibility),ground_cover.y);
	}
	if (foliage_lighting && object_surface > 0.5 && environment_debug == 0) { DIFFUSE_LIGHT = object_diffuse(NORMAL, LIGHT, lit); }
	if (ground_cover.x > 0.0 && environment_debug == 0) {
		vec3 snow_light = contact_illumination(vec3(0.64,0.72,0.81),vec3(1.0),lit,ambient_visibility) * terrain_gain;
		DIFFUSE_LIGHT = mix(DIFFUSE_LIGHT,snow_light,ground_cover.x);
	}
	if (foliage_lighting && mud_relief > 0.5 && environment_debug == 0) {
		DIFFUSE_LIGHT *= mud_relief_light(NORMAL,LIGHT);
	}
	if (environment_debug == 0) {
		vec3 paint = object_pigment - water_light.rgb * (1.0 - sun);
		vec3 target = world_native_linear(paint) * (DIFFUSE_LIGHT + (window_light.x + sun * window_light.y) * vec3(1.0,0.96,0.83));
		DIFFUSE_LIGHT = world_direct_light(target, LIGHT_COLOR, object_surface > 0.5 ? 1.0 : ground_exposure(world_daylight_gain, geographic_climate));
	}
	if (environment_debug == 1) { DIFFUSE_LIGHT = vec3(1.0 - step(0.55, ATTENUATION)); }
	}
}
