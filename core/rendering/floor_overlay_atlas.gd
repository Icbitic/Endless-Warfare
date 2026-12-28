class_name FloorOverlayAtlas
extends RefCounted

# Reuse the terrain's native corner silhouettes, retaining each floor tile's
# own pigments, cracks and phase. Quarters let differently worn tiles
# meet without compiling every possible combination of four floor materials.
var lookup: Dictionary = {}

func compile(original: Image, sources: Dictionary, borders: TerrainTransitionMasks) -> Image:
	# Preserve the authored pixels and full palette. Only boundary coverage is
	# compiled here; room damage and dynamic roof shade remain separate.
	var additions: Array[Image] = []
	var identical = {}
	if sources.is_empty(): return original
	var side = int(sources.values()[0].size.x)
	var mask_side = borders.side
	var half = side / 2
	var columns = original.get_width() / half
	for tile in sources:
		lookup[tile] = []
		var source: Rect2 = sources[tile]
		assert(source.size == Vector2.ONE * side)
		for corners in range(16):
			var quarters: Array = []
			for quarter in range(4):
				var offset = Vector2i(quarter % 2, quarter / 2) * half
				var mask_offset = Vector2i((3 - quarter) % 2, (3 - quarter) / 2) * half
				var options: Array[Rect2] = []
				for mask: PackedByteArray in borders.coverage[corners]:
					var pixels = original.get_region(Rect2i(Vector2i(source.position) + offset, Vector2i(half, half)))
					var count = 0
					for y in range(half):
						for x in range(half):
							var mx = (mask_offset.x + x) * mask_side / side
							var my = (mask_offset.y + y) * mask_side / side
							if mask[my * mask_side + mx] == 0:
								pixels.set_pixel(x, y, Color.TRANSPARENT)
							else:
								count += 1
					if count == 0:
						options.append(Rect2())
					elif count == half * half:
						options.append(Rect2(source.position + Vector2(offset), Vector2(half, half)))
					else:
						var data = pixels.get_data()
						if not identical.has(data):
							var target = Vector2i((additions.size() % columns) * half,
								original.get_height() + (additions.size() / columns) * half)
							identical[data] = Rect2(target, Vector2i(half, half))
							additions.append(pixels)
						options.append(identical[data])
				quarters.append(options)
			lookup[tile].append(quarters)
	var height = original.get_height() + ceili(float(additions.size()) / columns) * half
	var atlas = Image.create(original.get_width(), height, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.TRANSPARENT)
	atlas.blit_rect(original, Rect2i(Vector2i.ZERO, original.get_size()), Vector2i.ZERO)
	for index in range(additions.size()):
		atlas.blit_rect(additions[index], Rect2i(0, 0, half, half),
			Vector2i((index % columns) * half, original.get_height() + (index / columns) * half))
	return atlas

func has_tile(tile: int) -> bool:
	return lookup.has(tile)
