shader_type canvas_item;
render_mode unshaded;

// Only newly uploaded chunks fade. Loading a neighbour never changes the
// representation or opacity of the rest of the island.
uniform bool reveal_enabled = false;
uniform bool feather_crop = false;
uniform float art_stride = 1.0;
uniform sampler2D chunk_reveal : filter_nearest, repeat_disable;
uniform vec2 coverage_offset = vec2(0.0);
uniform vec2 native_size = vec2(1.0);
uniform float finite_world_size = 0.0;
uniform vec2 finite_view_origin = vec2(0.0);
uniform vec2 finite_reveal_origin = vec2(0.0);
uniform sampler2D cloud_shade_mask : filter_linear, repeat_disable;
uniform vec2 cloud_shade_scale = vec2(1.0);
uniform vec4 cloud_shade_axes = vec4(2.0, 0.0, 0.0, 2.0);
uniform float cloud_shade_strength = 0.54;
uniform float cloud_ray_scale = 1.0;
uniform bool cloud_shade_enabled = false;
uniform bool shelter_active = false;
uniform sampler2D shelter_map : filter_linear, repeat_disable;
uniform vec2 shelter_offset = vec2(0.0);
uniform int environment_debug = 0;
// A crown is 40 native pixels across. Give the streaming frontier enough
// room to dissolve the whole silhouette, rather than bisecting it at a tile.
const float FRONTIER_PIXELS = 48.0;
const float CLOUD_EXTINCTION = 28.0;

float reveal_at(ivec2 chunk) {
	vec2 first = finite_reveal_origin+vec2(chunk)*256.0;
	if (finite_world_size > 0.0 && (any(greaterThanEqual(first,vec2(finite_world_size))) || any(lessThanEqual(first+vec2(256.0),vec2(0.0))))) { return 1.0; }
	ivec2 size = textureSize(chunk_reveal, 0);
	if (all(greaterThanEqual(chunk, ivec2(0))) && all(lessThan(chunk, size))) {
		return texelFetch(chunk_reveal, chunk, 0).r;
	}
	return 0.0;
}

// Origin and texel footprint of the native image on the final display.
uniform vec4 raster = vec4(0.0, 0.0, 1.0, 1.0);
varying vec4 sprite_modulate;

float cloud_thickness(vec2 uv) {
	vec2 surfaces = texture(cloud_shade_mask, uv).rg;
	return surfaces.r - surfaces.g;
}

void vertex() {
	sprite_modulate = COLOR;
}

void fragment() {
	ivec2 size = textureSize(TEXTURE, 0);
	vec2 at = (FRAGCOORD.xy - raster.xy) * raster.zw;
	ivec2 texel = clamp(ivec2(floor(at + vec2(0.001))), ivec2(0), size - ivec2(1));
	vec2 span = raster.zw;
	vec4 paint;
	if (environment_debug != 0 || span.x <= 0.5) {
		paint = texelFetch(TEXTURE, texel, 0);
	} else if (span.x <= 1.0) {
		// Let the coverage filter taper out as each texel grows wider.
		// A magnified edge then keeps the exact colour of its source pixel.
		vec2 ramp = 2.0 * span - 1.0;
		span = max(vec2(0.001), ramp * ramp);
		vec2 within = fract(at);
		vec2 edge = within - clamp(within, span * 0.5, 1.0 - span * 0.5);
		paint = texture(TEXTURE, (floor(at) + 0.5 + edge / span) / vec2(size));
	} else {
		// Cover the screen pixel with four linear samples. Up to a 2:1
		// reduction the left/right weights are the exact overlap with the
		// adjacent texels. At 1:1 an aligned sample stays on its own centre.
		vec2 centre = floor(at) + 0.5;
		vec2 left = centre - max(vec2(0.0), 1.0 - 2.0 * fract(at) / span);
		vec2 right = centre + max(vec2(0.0), 1.0 - 2.0 * (1.0 - fract(at)) / span);
		vec4 bounds = vec4(left, right) / vec2(size).xyxy;
		paint = (texture(TEXTURE, bounds.xy) + texture(TEXTURE, bounds.zy)
			+ texture(TEXTURE, bounds.xw) + texture(TEXTURE, bounds.zw)) * 0.25;
	}
	COLOR = paint * sprite_modulate;
	// A fast wheel step can expose the edge of the last gameplay crop
	// before its fade finishes. Keep the interior fixed in world space.
	if (feather_crop && sprite_modulate.a < 1.0) {
		vec2 gap = min(UV,1.0-UV);
		COLOR.a *= smoothstep(0.0,0.10,gap.x)*smoothstep(0.0,0.10,gap.y);
	}
	if (environment_debug == 5 || (cloud_shade_enabled && environment_debug == 0)) {
		// Keep the tree-shadow contrast inside the patch of cloud shade.
		// Evaluate on the same texel centre as the native scene colour.
		vec2 cloud_uv = ((vec2(texel) + 0.5) / vec2(size) - 0.5) * cloud_shade_scale + 0.5;
		if (environment_debug == 5) {
			float coverage = cloud_shade_enabled ? texture(cloud_shade_mask, cloud_uv).a : 0.0;
			COLOR.rgb = vec3(step(0.5, coverage));
		} else {
			vec2 step_uv = cloud_shade_scale / (vec2(size) * art_stride);
			vec2 along = cloud_shade_axes.xy * step_uv;
			vec2 across = cloud_shade_axes.zw * step_uv;
			vec2 diagonal = along * 0.92 + across * 0.38;
			vec2 cross_diagonal = across * 0.92 - along * 0.38;
			float depth = cloud_thickness(cloud_uv) * 0.32 + 0.17 * (
				cloud_thickness(cloud_uv + diagonal) + cloud_thickness(cloud_uv - diagonal)
				+ cloud_thickness(cloud_uv + cross_diagonal) + cloud_thickness(cloud_uv - cross_diagonal));
			float shade = 1.0 - exp(-max(depth, 0.0) * CLOUD_EXTINCTION * cloud_ray_scale);
			// A cutaway roof admits only a small part of the passing
			// shade through its windows. The fire inside keeps burning.
			if (shelter_active) {
				vec2 mask_size = vec2(textureSize(shelter_map, 0));
				vec2 cell = shelter_offset + (vec2(texel) + 0.5) * (art_stride / 16.0);
				if (all(greaterThanEqual(cell, vec2(0.0))) && all(lessThan(cell, mask_size))) {
					float roof = textureLod(shelter_map, cell / mask_size, 0.0).r;
					shade *= 1.0 - 0.71 * smoothstep(0.69, 1.0, roof);
				}
			}
			// Cloud cover removes warm direct light while sky fill remains.
			COLOR.rgb *= vec3(1.0) - vec3(0.34, 0.27, 0.21) * (shade * cloud_shade_strength);
		}
	}
	vec2 local_point = floor(at * (native_size / vec2(size))) + vec2(0.5);
	vec2 world_pixel = finite_view_origin + local_point;
	bool backdrop = finite_world_size > 0.0 && (any(lessThan(world_pixel,vec2(0.0))) || any(greaterThanEqual(world_pixel,vec2(finite_world_size))));
	if (reveal_enabled && !backdrop) {
		vec2 point = (coverage_offset + local_point) / 256.0;
		ivec2 chunk = ivec2(floor(point));
		float reveal = reveal_at(chunk);
		// The fade is narrower than half a chunk. Only the nearest
		// vertical edge, horizontal edge and their shared corner can
		// reach this pixel, even when a diagonal chunk is missing.
		vec2 local = fract(point);
		vec2 edge = min(local, vec2(1.0) - local) * 256.0;
		ivec2 step_dir = ivec2(sign(local - vec2(0.5)));
		if (edge.x < FRONTIER_PIXELS) {
			reveal = min(reveal, reveal_at(chunk + ivec2(step_dir.x, 0)) + smoothstep(0.0, FRONTIER_PIXELS, edge.x));
		}
		if (edge.y < FRONTIER_PIXELS) {
			reveal = min(reveal, reveal_at(chunk + ivec2(0, step_dir.y)) + smoothstep(0.0, FRONTIER_PIXELS, edge.y));
			if (edge.x < FRONTIER_PIXELS) {
				reveal = min(reveal, reveal_at(chunk + step_dir) + smoothstep(0.0, FRONTIER_PIXELS, length(edge)));
			}
		}
		COLOR.a *= reveal;
	}
}
