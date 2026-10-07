class_name MudTerrainAtlas
extends RefCounted

# Compile the grass/mud/water corner combinations once on the main thread.
# Original source files stay untouched. Workers select one immutable rectangle
# per display tile, including banks where opaque mud art would cover the water.
const CORNER_BITS = [0, 2, 6, 8]

static func compile(original: Image, shores: Array, source: TileSetAtlasSource) -> Dictionary:
	var mud_images = {}
	var mud_rects = {}
	var variants: Dictionary = source.get_meta("variants")
	var grass = original.get_region(Rect2i(shores[15][0]))
	var grass_color = grass.get_pixel(0, 0)
	for corners in range(1, 16):
		var mask = 0
		for corner in range(4):
			if corners & (1 << corner):
				mask |= 1 << CORNER_BITS[corner]
		mud_images[corners] = []
		mud_rects[corners] = []
		for coordinate in variants.get(mask, []):
			var rect = Rect2(source.get_tile_texture_region(coordinate))
			mud_rects[corners].append(rect)
			mud_images[corners].append(original.get_region(Rect2i(rect)))
	# The mud atlas has no two opposite-corner tiles. Reuse the corresponding
	# single-corner quarters so diagonal patches never fall back to a full tile.
	for corners in [6, 9]:
		var first = 1 if corners == 6 else 0
		var second = 2 if corners == 6 else 3
		for a in mud_images[1 << first]:
			for b in mud_images[1 << second]:
				var image: Image = grass.duplicate()
				for part in [[first, a], [second, b]]:
					var offset = Vector2i((part[0] % 2) * 4, (part[0] / 2) * 4)
					image.blit_rect(part[1], Rect2i(offset, Vector2i(4, 4)), offset)
				mud_images[corners].append(image)
	var lookup = {}
	var additions: Array[Image] = []
	var width = original.get_width()
	var columns = width / WorldTypes.CELL_SIZE
	for land in range(1, 16):
		for mud in range(1, 16):
			if (mud & land) != mud:
				continue
			var key = land | (mud << 4)
			if land == 15 and not mud_rects[mud].is_empty():
				lookup[key] = mud_rects[mud]
				continue
			lookup[key] = []
			for shore_rect in shores[land]:
				for mud_image in mud_images[mud]:
					var image: Image
					if land == 15:
						image = mud_image
					else:
						image = original.get_region(Rect2i(shore_rect))
						for y in range(8):
							for x in range(8):
								# Preserve authored water and the complete shore outline.
								if image.get_pixel(x, y) == grass_color:
									image.set_pixel(x, y, mud_image.get_pixel(x, y))
					var origin = Vector2i((additions.size() % columns) * 8, original.get_height() + (additions.size() / columns) * 8)
					lookup[key].append(Rect2(origin, Vector2i(8, 8)))
					additions.append(image)
	var height = original.get_height() + ceili(float(additions.size()) / columns) * 8
	var atlas = Image.create(width, height, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.TRANSPARENT)
	atlas.blit_rect(original, Rect2i(Vector2i.ZERO, original.get_size()), Vector2i.ZERO)
	for index in range(additions.size()):
		atlas.blit_rect(additions[index], Rect2i(0, 0, 8, 8), Vector2i((index % columns) * 8, original.get_height() + (index / columns) * 8))
	return {"image": atlas, "lookup": lookup}
