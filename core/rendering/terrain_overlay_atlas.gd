class_name TerrainOverlayAtlas
extends RefCounted

# Paint a material through a shared border family, clipping it to the existing
# shore interiors. Palette and texture belong to the material, not each pair.
# Original regions are reused when the composed pixels match the source art.

static func compile(original: Image, shores: Array, borders: TerrainTransitionMasks, texture: Image, palette: PackedColorArray) -> Dictionary:
	var images = {}
	var native_regions = {}
	var backing_color = palette[0]
	for corners in range(1, 16):
		images[corners] = []
		native_regions[corners] = []
		for variant in range(borders.tags[corners].size()):
			var image = borders.paint(corners, variant, texture, palette)
			images[corners].append(image)
			if variant < borders.regions[corners].size():
				var rect: Rect2 = borders.regions[corners][variant]
				if image.get_data() == original.get_region(Rect2i(rect)).get_data():
					native_regions[corners].append(rect)
	var lookup = {}
	var additions: Array[Image] = []
	var identical = {}
	var width = original.get_width()
	var side = borders.side
	var columns = width / side
	for land in range(1, 16):
		for overlay in range(1, 16):
			if (overlay & land) != overlay:
				continue
			var key = land | (overlay << 4)
			if land == 15 and native_regions[overlay].size() == images[overlay].size():
				lookup[key] = native_regions[overlay]
				continue
			lookup[key] = []
			for shore_rect in shores[land]:
				for overlay_image in images[overlay]:
					var image: Image
					if land == 15:
						image = overlay_image
					else:
						image = original.get_region(Rect2i(shore_rect))
						for y in range(side):
							for x in range(side):
								# Preserve authored water and the complete shore outline.
								if image.get_pixel(x, y) == backing_color:
									image.set_pixel(x, y, overlay_image.get_pixel(x, y))
					var pixels = image.get_data()
					if not identical.has(pixels):
						var origin = Vector2i((additions.size() % columns) * side, original.get_height() + (additions.size() / columns) * side)
						identical[pixels] = Rect2(origin, Vector2i(side, side))
						additions.append(image)
					# Share storage without changing variant order or selection weight.
					lookup[key].append(identical[pixels])
	var height = original.get_height() + ceili(float(additions.size()) / columns) * side
	var atlas = Image.create(width, height, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.TRANSPARENT)
	atlas.blit_rect(original, Rect2i(Vector2i.ZERO, original.get_size()), Vector2i.ZERO)
	for index in range(additions.size()):
		atlas.blit_rect(additions[index], Rect2i(0, 0, side, side), Vector2i((index % columns) * side, original.get_height() + (index / columns) * side))
	return {"image": atlas, "lookup": lookup}
