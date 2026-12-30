// An exposed wall is inset from the tile edge. Where a real floor meets it,
// close the transparent gutter with a recessed sill. Diagonal paving is
// allowed only inside a bend. Four walls sharing the same vertex need
// the same infill. An exposed outside corner keeps its cutaway.
bool wall_lining(ivec2 p, int walls, int floors) {
	int side = p.x < 3 ? 8 : (p.x >= 13 ? 32 : 0);
	int end = p.y < 2 ? 2 : (p.y >= 14 ? 128 : 0);
	if ((floors & (side | end)) != 0) { return true; }
	if ((walls & side) == 0 || (walls & end) == 0) { return false; }
	int corner = (p.y < 8 ? 1 : 64) * (p.x < 8 ? 1 : 4);
	return ((floors | walls) & corner) != 0;
}

// Read the original crack through a cell-wide transform. The same
// transform applies to all four quarters, irrespective of missing pieces.
vec3 weathered_floor(vec3 stone, ivec2 cell, int flags) {
	int phase = flags >> 14;
	if ((phase & 1) != 0) { cell.x = 15 - cell.x; }
	if ((phase & 2) != 0) { cell.y = 15 - cell.y; }
	if ((phase & 4) != 0) { cell = cell.yx; }
	ivec2 uv = ivec2(((flags >> 8) & 15) * 16, textureSize(terrain_patterns, 0).y - 16) + cell;
	vec3 mask = texelFetch(terrain_patterns, uv, 0).rgb;
	int fracture = (flags >> 12) & 3;
	float ink = fracture == 2 ? mask.b : (fracture == 1 ? mask.g : 1.0);
	float tint = ink < 0.3 ? 0.52 : (ink < 0.4 ? 0.72 : 1.0);
	int depth = int(round(mask.r * 255.0));
	if (depth == 1) { stone *= 0.88; }
	if (depth == 2) { stone = mix(stone, vec3(0.58, 0.60, 0.35), 0.63); }
	if (depth > 2) { stone = mix(stone, vec3(0.39, 0.46, 0.27), 0.76); }
	return stone * tint;
}

// The painting and its relief occupy matching 16-pixel slots. Indoor
// shadows query the same surface that draws the furniture.
ivec2 furnishing_pixel(int slot, ivec2 cell) {
	return ivec2(0,656) + ivec2(slot % 16, slot / 16)*16 + cell;
}

vec4 furnishing_relief(ivec2 uv) {
	return texelFetch(terrain_patterns,uv + ivec2(0,80),0);
}

// A regional master has one strip per finish. Every slot is a native
// cell. The last four are quarters of a seamless 2 x 2 floor repeat.
vec4 regional_tile(int row, int column, ivec2 cell) {
	return texelFetch(terrain_patterns, ivec2(16 * column, 816 + 16 * row) + cell, 0);
}

// The side walls carry the masonry up to a junction. Keep the post in
// front, including at T pieces, without stretching a tile around corners.
vec3 regional_wall(int row, ivec2 cell, int mask) {
	int axis = mask & 170;
	int column = 2;
	if (axis == 40 || (cell.x < 3 && (axis & 8) != 0) || (cell.x > 12 && (axis & 32) != 0)) {
		column = 0;
	} else if (axis == 130 || (cell.y < 2 && (axis & 2) != 0) || (cell.y > 13 && (axis & 128) != 0)) {
		column = 1;
	}
	return regional_tile(row, column, cell).rgb;
}

// Select the native painting for the same physical fitting. The base
// catalogue supplies relief, lighting and the alternate rust bedding.
vec4 regional_fitting(int row, int slot, ivec2 cell, ivec2 fallback) {
	if (slot >= 73) {
		// The 128 finishes are followed by eight rows per district role.
		return regional_tile(128 + 8 * (slot - 73) + row / 16, row % 16, cell);
	}
	if (slot == 68 || slot == 69) { return regional_tile(row, slot - 64, cell); }
	if (slot == 50 || slot == 52) { return regional_tile(row, slot == 50 ? 6 : 7, cell); }
	if (slot < 48) {
		int part = slot % 24;
		if (slot >= 24) { cell = cell.yx; }
		if (part >= 22) { return regional_tile(row, 8 + (part & 1), cell); }
		if (part < 4) {
			if (part >= 2) { cell.x = 15 - cell.x; part = 3 - part; }
			return regional_tile(row, 10 + part, cell);
		}
	}
	return texelFetch(terrain_patterns, fallback, 0);
}

// SettlementAtlas shares the nearest-sampled terrain texture. Every pattern
// repeats on an integral divisor of 512, including at the edge of a chunk.
vec3 settlement_surface(vec3 pigment, vec2 local, vec4 attributes, out vec4 relief) {
	relief = vec4(0.0);
	ivec2 point = ivec2(floor(local * 2.0));
	ivec2 cell = point & ivec2(15);
	int neighbors = int(attributes.x);
	int flags = int(attributes.z);
	int style = (flags & 255) - 1;
	if (attributes.w == 10.0) {
		vec3 floor_color;
		if (style >= 6) {
			int quadrant = ((point.x >> 4) & 1) + ((point.y >> 3) & 2);
			floor_color = regional_tile(style - 6, 12 + quadrant, cell).rgb;
		} else {
			ivec2 origin = ivec2(160, 0) + ivec2(style % 3, style / 3) * 32;
			floor_color = texelFetch(terrain_patterns, origin + (point & ivec2(31)), 0).rgb;
		}
		if (flags >= 256) { floor_color = weathered_floor(floor_color, cell, flags); }
		// Values above the eight connection bits select a cutaway furnishing.
		// Keep the single floor draw and its weather and light receivers.
		int path = int(attributes.y);
		if (path >= 256) {
			int slot = path - 256;
			ivec2 uv = furnishing_pixel(slot,cell);
			vec4 furnishing = style >= 6 ? regional_fitting(style - 6, slot, cell, uv) : texelFetch(terrain_patterns, uv, 0);
			if (furnishing.a == 1.0) {
				relief = furnishing_relief(uv);
				return palette_source(furnishing.rgb);
			}
			floor_color = mix(floor_color, furnishing.rgb, furnishing.a);
			path = 0;
		}
		bool across = (neighbors & 40) == 40 && (path & 130) != 0;
		bool along = (neighbors & 130) == 130 && (path & 40) != 0;
		if (across || along) {
			int depth = across ? cell.y : cell.x;
			if ((path & 160) != 0) { depth = 15 - depth; }
			if (depth <= 4) {
				if (style >= 6) { return palette_source(regional_tile(style - 6, 0, ivec2(6, 13 - depth)).rgb); }
				int step_tone = depth == 0 ? 1 : (depth == 4 ? 5 : 3);
				return palette_source(texelFetch(terrain_patterns, ivec2(160 + step_tone, 64 + style), 0).rgb);
			}
		}
		// Seat the skirting in the room where the wall survives.
		bool border = ((neighbors & 2) != 0 && cell.y < 2) || ((neighbors & 8) != 0 && cell.x < 1)
			|| ((neighbors & 32) != 0 && cell.x == 15) || ((neighbors & 128) != 0 && cell.y == 15);
		return palette_source(floor_color * (border ? 0.81 : 1.0));
	}

	if (style >= 6) { return palette_source(regional_wall(style - 6, cell, neighbors)); }
	// Source wall inks run from dark joints to sun-facing capstones.
	int tone = int(pigment.r > 0.063) + int(pigment.r > 0.11) + int(pigment.r > 0.17)
		+ int(pigment.r > 0.224) + int(pigment.r > 0.285);
	bool horizontal = (neighbors & 170) == 40;
	bool vertical = (neighbors & 170) == 130;
	bool wood = style == 1 || style == 4;
	if (horizontal) {
		if (cell.y == 1) { tone = 1; }
		if (cell.y == 2) { tone = 5; }
		if (cell.y == 9) { tone = 2; }
		if (wood) {
			if (cell.y == 5 || cell.y == 10) { tone = 1; }
			if (cell.y == 6) { tone = 3; }
			if (cell.y == 11) { tone = 6; }
		}
	} else if (vertical) {
		if (cell.x == 2 || cell.x == 13) { tone = 1; }
		if (cell.x == 3) { tone = 5; }
		if (cell.x == 12) { tone = 2; }
		if (wood && (cell.x == 5 || cell.x == 10)) { tone = 2; }
	} else if (max(abs(cell.x - 7), abs(cell.y - 6)) <= 4) {
		ivec2 post = ivec2(176 + 9 * style, 64) + cell - ivec2(3, 2);
		return palette_source(texelFetch(terrain_patterns, post, 0).rgb);
	}
	return palette_source(texelFetch(terrain_patterns, ivec2(160 + tone, 64 + style), 0).rgb);
}

vec4 settlement_lane(vec2 local, vec4 attributes, out int tread) {
	ivec2 cell = ivec2(floor(local * 2.0)) & ivec2(15);
	int lane = int(attributes.z) - 1;
	int style = lane & 1;
	// Three low bits select material and wheel wear. A filled corner
	// uses the continuous surface without a seam between adjacent lanes.
	int corner = (cell.x >> 3) + (cell.y >> 3) * 2;
	ivec2 origin = (lane & (8 << corner)) != 0 ? ivec2(144, 80) : ivec2(attributes.xy);
	vec4 marks = texelFetch(terrain_patterns, origin + cell, 0);
	int pair = int(round(marks[(lane >> 1) & 3] * 255.0));
	// The softer track follows the original contour even over paving.
	tread = pair & 7;
	int tone = (pair >> (style * 3)) & 7;
	if (tone == 0) { return vec4(0.0); }
	vec3 pigment = texelFetch(terrain_patterns, ivec2(168 + tone, 64 + style), 0).rgb;
	return vec4(palette_source(pigment), 1.0);
}
