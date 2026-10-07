class_name TerrainBlendAtlas
extends RefCounted

# A material per corner, rather than one bitmask per terrain pair. All five
# materials can meet in one display tile; workers read this immutable table.
# Reuse every original grass/mud/water rectangle exactly, including variants.
enum Surface { WATER, GRASS, MUD, SAND, WET_SAND }
const COUNT = 5
const SAND_ART = preload("res://asset/terrain/beach-sand.png")

static func key(a: int, b: int, c: int, d: int) -> int:
	return a | (b << 3) | (c << 6) | (d << 9)

static func compile(original: Image, shores: Array, mud: Dictionary) -> Dictionary:
	var art = SAND_ART.get_image()
	var lookup = {}
	var additions: Array[Image] = []
	var identical = {}
	var columns = original.get_width() / 8
	var water = original.get_pixel(64, 24)
	var grass = original.get_pixel(0, 0)
	var mud_options: Array = mud[15 | (15 << 4)]
	for a in range(COUNT):
		for b in range(COUNT):
			for c in range(COUNT):
				for d in range(COUNT):
					var materials = [a, b, c, d]
					var land = 0
					var soil = 0
					var beach = false
					for corner in range(4):
						land |= int(materials[corner] != Surface.WATER) << corner
						soil |= int(materials[corner] == Surface.MUD) << corner
						beach = beach or materials[corner] >= Surface.SAND
					var id = key(a, b, c, d)
					if not beach:
						lookup[id] = mud[land | (soil << 4)] if soil else shores[land]
						continue
					lookup[id] = []
					for variant in range(2):
						var image = original.get_region(Rect2i(shores[land][0]))
						var soil_image = original.get_region(Rect2i(mud_options[variant % mud_options.size()]))
						for y in range(8):
							for x in range(8):
								# Keep the authored sea silhouette. Sandy coast pixels
								# replace the vertical grassy bank with a flat damp lip.
								if image.get_pixel(x, y) == water:
									continue
								var material = _material_at(materials, x, y)
								if material >= Surface.SAND:
									var tile = variant + (2 if material == Surface.WET_SAND else 0)
									image.set_pixel(x, y, art.get_pixel(tile * 8 + x, y))
								elif material == Surface.MUD and image.get_pixel(x, y) == grass:
									image.set_pixel(x, y, soil_image.get_pixel(x, y))
						# Different corner keys can produce identical native pixels.
						# Share those rectangles and their optional animation strips.
						var pixels = image.get_data()
						if not identical.has(pixels):
							var origin = Vector2i((additions.size() % columns) * 8, original.get_height() + (additions.size() / columns) * 8)
							identical[pixels] = Rect2(origin, Vector2i(8, 8))
							additions.append(image)
						lookup[id].append(identical[pixels])
	var height = original.get_height() + ceili(float(additions.size()) / columns) * 8
	var atlas = Image.create(original.get_width(), height, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.TRANSPARENT)
	atlas.blit_rect(original, Rect2i(Vector2i.ZERO, original.get_size()), Vector2i.ZERO)
	for index in range(additions.size()):
		atlas.blit_rect(additions[index], Rect2i(0, 0, 8, 8), Vector2i((index % columns) * 8, original.get_height() + (index / columns) * 8))
	return {"image": atlas, "lookup": lookup}

static func _material_at(materials: Array, x: int, y: int) -> int:
	var u = (x + 0.5) / 8.0
	var v = (y + 0.5) / 8.0
	var weights = [(1.0 - u) * (1.0 - v), u * (1.0 - v), (1.0 - u) * v, u * v]
	var totals = PackedFloat32Array([0, 0, 0, 0, 0])
	for corner in range(4):
		totals[materials[corner]] += weights[corner]
	var best = Surface.GRASS
	for material in range(Surface.MUD, COUNT):
		if totals[material] > totals[best]:
			best = material
	return best
