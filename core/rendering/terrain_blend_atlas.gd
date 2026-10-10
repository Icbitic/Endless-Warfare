class_name TerrainBlendAtlas
extends RefCounted

# A material per corner, rather than one bitmask per terrain pair. All four
# materials can meet in one display tile; workers read this immutable table.
# Reuse every original grass/mud/water rectangle exactly, including variants.
enum Surface { WATER, GRASS, MUD, SAND, GENTLE_GRASS, GENTLE_MUD }
enum Receiver { NONE, EARTH, MUD, SAND }
const COUNT = 4
const PROFILE_COUNT = 6
const MATERIALS = [0, 1, 2, 3, 1, 2]
const GENTLE = [false, false, false, true, true, true]
const SAND_ART = preload("res://asset/terrain/beach-sand.png")

static func key(a: int, b: int, c: int, d: int) -> int:
	return a | (b << 3) | (c << 6) | (d << 9)

static func profiled(material: int, gentle: bool) -> int:
	if material == Surface.GRASS:
		return Surface.GENTLE_GRASS if gentle else Surface.GRASS
	if material == Surface.MUD:
		return Surface.GENTLE_MUD if gentle else Surface.MUD
	if material == Surface.SAND:
		return Surface.SAND
	return Surface.WATER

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
						beach = beach or materials[corner] == Surface.SAND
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
								# replace the vertical grassy bank with a flat sandy lip.
								if image.get_pixel(x, y) == water:
									continue
								var material = _material_at(materials, x, y)
								if material == Surface.SAND:
									image.set_pixel(x, y, art.get_pixel(variant * 8 + x, y))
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
	return _compile_profiles(atlas, lookup, shores, mud, art)

static func _compile_profiles(base: Image, materials: Dictionary, shores: Array, mud: Dictionary, art: Image) -> Dictionary:
	var lookup = {}
	var receivers = {}
	var additions: Array[Image] = []
	var identical = {}
	var columns = base.get_width() / 8
	var water = base.get_pixel(64, 24)
	var grass = base.get_pixel(0, 0)
	var mud_rect: Rect2 = mud[15 | (15 << 4)][0]
	var soil = base.get_pixelv(Vector2i(mud_rect.position))
	var empty = PackedByteArray()
	empty.resize(64)
	var rims = {}
	for a in range(PROFILE_COUNT):
		for b in range(PROFILE_COUNT):
			for c in range(PROFILE_COUNT):
				for d in range(PROFILE_COUNT):
					var types = [a, b, c, d]
					var ground = [MATERIALS[a], MATERIALS[b], MATERIALS[c], MATERIALS[d]]
					var id = key(a, b, c, d)
					var options: Array = materials[key(ground[0], ground[1], ground[2], ground[3])]
					if types.all(func(value): return value < 3):
						lookup[id] = options
						for region in options:
							receivers[region] = empty
						continue
					var land = 0
					for bit in range(4):
						land |= int(ground[bit] != Surface.WATER) << bit
					lookup[id] = []
					for variant in range(mini(2, options.size())):
						var image = base.get_region(Rect2i(options[variant]))
						var face_region: Rect2 = shores[land][variant % shores[land].size()]
						var face = base.get_region(Rect2i(face_region))
						if not rims.has(face_region):
							rims[face_region] = _rim_distances(face, water)
						var rim: PackedByteArray = rims[face_region]
						var mask = PackedByteArray()
						mask.resize(64)
						for y in range(8):
							for x in range(8):
								if face.get_pixel(x, y) == water:
									continue
								var u = (x + 0.5) / 8.0
								var v = (y + 0.5) / 8.0
								var weights = [(1.0-u)*(1.0-v), u*(1.0-v), (1.0-u)*v, u*v]
								var mass = 0.0
								var raised = 0.0
								for bit in range(4):
									if ground[bit] != Surface.WATER:
										mass += weights[bit]
										raised += weights[bit] * float(not GENTLE[types[bit]])
								var steep = raised / maxf(0.001, mass)
								var material = _material_at(ground, x, y)
								if material == Surface.SAND:
									steep = 0.0
								# The original corner silhouette is immutable. Layer ranks
								# lower the bank in whole pixels and taper its end cap.
								var source = face.get_pixel(x, y)
								var rank = _face_rank(source)
								if rank >= 0.0:
									if rank >= 1.0 - steep * 0.9:
										image.set_pixel(x, y, source)
									else:
										image.set_pixel(x, y, grass if material == Surface.GRASS else (soil if material == Surface.MUD else art.get_pixel(variant * 8 + x, y)))
								if material == Surface.SAND:
									mask[y * 8 + x] = Receiver.SAND * 85
								elif steep < 0.5 and rim[y * 8 + x] <= 4:
									# A low bank has a two-pixel exposed substrate rim.
									# Its grass remains above regular wash, including at
									# rounded corners and low/raised profile joins.
									var outer = rim[y * 8 + x] <= 1
									image.set_pixel(x, y, (Color8(120, 105, 86) if outer else Color8(139, 127, 92)) if material == Surface.GRASS else (Color8(88, 77, 63) if outer else soil))
									mask[y * 8 + x] = (Receiver.EARTH if material == Surface.GRASS else Receiver.MUD) * 85
						var fingerprint = image.get_data()
						fingerprint.append_array(mask)
						if not identical.has(fingerprint):
							var position = Vector2i((additions.size() % columns) * 8, base.get_height() + (additions.size() / columns) * 8)
							var region = Rect2(position, Vector2i(8, 8))
							identical[fingerprint] = region
							receivers[region] = mask
							additions.append(image)
						lookup[id].append(identical[fingerprint])
	var atlas = Image.create(base.get_width(), base.get_height() + ceili(float(additions.size()) / columns) * 8, false, Image.FORMAT_RGBA8)
	atlas.fill(Color(0, 0, 0, 0))
	atlas.blit_rect(base, Rect2i(Vector2i.ZERO, base.get_size()), Vector2i.ZERO)
	for index in range(additions.size()):
		atlas.blit_rect(additions[index], Rect2i(0, 0, 8, 8), Vector2i((index % columns) * 8, base.get_height() + (index / columns) * 8))
	return {"image": atlas, "lookup": lookup, "receivers": receivers}

static func _rim_distances(face: Image, water: Color) -> PackedByteArray:
	# Sixteen authored silhouettes share this tiny compilation stencil. Integer
	# distances follow the rounded pixel outline; there is no runtime shader rim
	# or new terrain cell type, and no filtering can leak wash into meadow grass.
	var sources: Array[Vector2i] = []
	for y in range(8):
		for x in range(8):
			if face.get_pixel(x, y) == water:
				sources.append(Vector2i(x, y))
	var result = PackedByteArray()
	result.resize(64)
	result.fill(255)
	for y in range(8):
		for x in range(8):
			for source in sources:
				result[y * 8 + x] = mini(result[y * 8 + x], Vector2i(x, y).distance_squared_to(source))
	return result

static func _face_rank(color: Color) -> float:
	if color == Color8(139, 127, 92): return 0.25
	if color == Color8(120, 105, 86): return 0.5
	if color == Color8(88, 77, 63): return 0.75
	if color == Color8(57, 50, 41): return 0.9
	if color == Color8(54, 99, 101) or color == Color8(42, 78, 79): return 1.0
	return -1.0

static func _material_at(materials: Array, x: int, y: int) -> int:
	var point = Vector2(x + 0.5, y + 0.5)
	point += PixelTerrainEdge.offset(point)
	var u = point.x / 8.0
	var v = point.y / 8.0
	var weights = [(1.0 - u) * (1.0 - v), u * (1.0 - v), (1.0 - u) * v, u * v]
	var totals = PackedFloat32Array([0, 0, 0, 0])
	for corner in range(4):
		totals[materials[corner]] += weights[corner]
	var best = Surface.GRASS
	for material in range(Surface.MUD, COUNT):
		if totals[material] > totals[best]:
			best = material
	return best
