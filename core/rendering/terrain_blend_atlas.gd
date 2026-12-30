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
# Top-left texel of the first live 16px grass tile in Tiles.png.
const GRASS_KEY = Vector2i(0, 256)
const SAND_ART = preload("res://asset/terrain/beach-sand.png")
const DRY_LAYERS: Array[int] = [Surface.MUD, Surface.SAND]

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

static func compile(original: Image, shores: Array, mud: Dictionary, borders: TerrainTransitionMasks) -> Dictionary:
	var art = SAND_ART.get_image()
	var lookup = {}
	var additions: Array[Image] = []
	var identical = {}
	var side = borders.side
	var columns = original.get_width() / side
	var water = original.get_pixelv(Vector2i(shores[0][0].position))
	var grass = original.get_pixelv(GRASS_KEY)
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
					var sand_corners = 0
					for corner in range(4):
						sand_corners |= int(materials[corner] == Surface.SAND) << corner
					for variant in range(maxi(2, borders.coverage[sand_corners].size())):
						var image = original.get_region(Rect2i(shores[land][0]))
						var soil_image = original.get_region(Rect2i(mud_options[variant % mud_options.size()]))
						var material_tile = _material_tile(materials, borders, variant)
						for y in range(side):
							for x in range(side):
								# Keep the authored sea silhouette. Sandy coast pixels
								# replace the vertical grassy bank with a flat sandy lip.
								if image.get_pixel(x, y) == water:
									continue
								var material = material_tile[y * side + x]
								if material == Surface.SAND:
									image.set_pixel(x, y, art.get_pixel((variant % 2) * side + x, y))
								elif material == Surface.MUD and image.get_pixel(x, y) == grass:
									image.set_pixel(x, y, soil_image.get_pixel(x, y))
						# Different corner keys can produce identical native pixels.
						# Share those rectangles and their optional animation strips.
						var pixels = image.get_data()
						if not identical.has(pixels):
							var origin = Vector2i((additions.size() % columns) * side, original.get_height() + (additions.size() / columns) * side)
							identical[pixels] = Rect2(origin, Vector2i(side, side))
							additions.append(image)
						lookup[id].append(identical[pixels])
	var height = original.get_height() + ceili(float(additions.size()) / columns) * side
	var atlas = Image.create(original.get_width(), height, false, Image.FORMAT_RGBA8)
	atlas.fill(Color.TRANSPARENT)
	atlas.blit_rect(original, Rect2i(Vector2i.ZERO, original.get_size()), Vector2i.ZERO)
	for index in range(additions.size()):
		atlas.blit_rect(additions[index], Rect2i(0, 0, side, side), Vector2i((index % columns) * side, original.get_height() + (index / columns) * side))
	return _compile_profiles(atlas, lookup, shores, mud, art, borders)

static func _compile_profiles(base: Image, materials: Dictionary, shores: Array, mud: Dictionary, art: Image, borders: TerrainTransitionMasks) -> Dictionary:
	var lookup = {}
	var receivers = {}
	var bank_faces = {}
	var additions: Array[Image] = []
	var identical = {}
	var side = borders.side
	var columns = base.get_width() / side
	var water = base.get_pixelv(Vector2i(shores[0][0].position))
	var grass = base.get_pixelv(GRASS_KEY)
	# Read the five strata from the straight south bank. Recolouring a
	# swatch in Aseprite must not change the cliff mask or the wash strip.
	var bank = base.get_region(Rect2i(shores[3][0]))
	var lip = bank.get_pixel(0, 4)
	var upper = bank.get_pixel(2, 4)
	var lower = bank.get_pixel(0, 5)
	var ranks = {lip: 0.25, upper: 0.5, lower: 0.75, bank.get_pixel(0, 6): 0.9, bank.get_pixel(0, 7): 0.95}
	var mud_rect: Rect2 = mud[15 | (15 << 4)][0]
	var soil = base.get_pixelv(Vector2i(mud_rect.position))
	var rim_width = maxf(1.0, side * 0.25)
	var rim_width_squared = rim_width * rim_width
	var empty = PackedByteArray()
	empty.resize(side * side)
	var rims = {}
	for a in range(PROFILE_COUNT):
		for b in range(PROFILE_COUNT):
			for c in range(PROFILE_COUNT):
				for d in range(PROFILE_COUNT):
					var types = [a, b, c, d]
					var ground = [MATERIALS[a], MATERIALS[b], MATERIALS[c], MATERIALS[d]]
					var id = key(a, b, c, d)
					var options: Array = materials[key(ground[0], ground[1], ground[2], ground[3])]
					var land = 0
					for bit in range(4):
						land |= int(ground[bit] != Surface.WATER) << bit
					if types.all(func(value): return value < 3):
						lookup[id] = options
						for variant in range(options.size()):
							var region: Rect2 = options[variant]
							receivers[region] = empty
							var stencil = base.get_region(Rect2i(shores[land][variant % shores[land].size()]))
							bank_faces[region] = _bank_faces(stencil, ranks)
						continue
					lookup[id] = []
					for variant in range(options.size() if Surface.SAND in ground else mini(2, options.size())):
						var image = base.get_region(Rect2i(options[variant]))
						var material_tile = _material_tile(ground, borders, variant)
						var face_region: Rect2 = shores[land][variant % shores[land].size()]
						var face = base.get_region(Rect2i(face_region))
						if not rims.has(face_region):
							rims[face_region] = _rim_distances(face, water)
						var rim: PackedByteArray = rims[face_region]
						var mask = PackedByteArray()
						mask.resize(side * side)
						var faces = PackedByteArray()
						faces.resize(side * side)
						for y in range(side):
							for x in range(side):
								if face.get_pixel(x, y) == water:
									continue
								var u = (x + 0.5) / float(side)
								var v = (y + 0.5) / float(side)
								var weights = [(1.0-u)*(1.0-v), u*(1.0-v), (1.0-u)*v, u*v]
								var mass = 0.0
								var raised = 0.0
								for bit in range(4):
									if ground[bit] != Surface.WATER:
										mass += weights[bit]
										raised += weights[bit] * float(not GENTLE[types[bit]])
								var steep = raised / maxf(0.001, mass)
								var material = material_tile[y * side + x]
								if material == Surface.SAND:
									steep = 0.0
								# The original corner silhouette is immutable. Layer ranks
								# lower the bank in whole pixels and taper its end cap.
								var source = face.get_pixel(x, y)
								var rank: float = ranks.get(source, -1.0)
								if rank >= 0.0:
									if rank >= 1.0 - steep * 0.9:
										image.set_pixel(x, y, source)
										faces[y * side + x] = 1
									else:
										image.set_pixel(x, y, grass if material == Surface.GRASS else (soil if material == Surface.MUD else art.get_pixel((variant % 2) * side + x, y)))
								if material == Surface.SAND:
									mask[y * side + x] = Receiver.SAND * 85
								elif steep < 0.5 and rim[y * side + x] <= rim_width_squared:
									# Expose a narrow substrate strip along a low bank.
									# Its grass remains above regular wash, including at
									# rounded corners and low/raised profile joins.
									# Taper from four earth pixels to one at the bluff.
									# Space the wash steps across that same narrowing strip.
									var width = roundf(lerpf(rim_width, 1.0, steep * 2.0))
									var inset = sqrt(float(rim[y * side + x])) / width
									if inset > 1.0: continue
									var outer = inset <= 0.5
									var exposed = (upper if outer else lip) if material == Surface.GRASS else (lower if outer else soil)
									image.set_pixel(x, y, exposed)
									mask[y * side + x] = (Receiver.EARTH if material == Surface.GRASS else Receiver.MUD) * 85
									# Low receivers use the otherwise empty face byte.
									faces[y * side + x] = roundi(inset * 16.0)
						var fingerprint = image.get_data()
						fingerprint.append_array(mask)
						fingerprint.append_array(faces)
						if not identical.has(fingerprint):
							var position = Vector2i((additions.size() % columns) * side, base.get_height() + (additions.size() / columns) * side)
							var region = Rect2(position, Vector2i(side, side))
							identical[fingerprint] = region
							receivers[region] = mask
							bank_faces[region] = faces
							additions.append(image)
						lookup[id].append(identical[fingerprint])
	var atlas = Image.create(base.get_width(), base.get_height() + ceili(float(additions.size()) / columns) * side, false, Image.FORMAT_RGBA8)
	atlas.fill(Color(0, 0, 0, 0))
	atlas.blit_rect(base, Rect2i(Vector2i.ZERO, base.get_size()), Vector2i.ZERO)
	for index in range(additions.size()):
		atlas.blit_rect(additions[index], Rect2i(0, 0, side, side), Vector2i((index % columns) * side, base.get_height() + (index / columns) * side))
	for region: Rect2 in bank_faces:
		_mark_lip(atlas.get_region(Rect2i(region)), water, bank_faces[region], receivers[region])
	return {"image": atlas, "lookup": lookup, "receivers": receivers,"bank_faces":bank_faces}

# Follow the final bank outline in whole texels. Only the dry side can
# receive a lip. Keep the existing face (1) and wash (4–16) codes intact.
static func _mark_lip(tile: Image, water: Color, profile: PackedByteArray, wash: PackedByteArray) -> void:
	var side = tile.get_width()
	var seeds: Array[Vector2i] = []
	for y in side:
		for x in side:
			var i = y * side + x
			if profile[i] == 1 or (wash[i] == 0 and tile.get_pixel(x, y) == water):
				seeds.append(Vector2i(x, y))
	if seeds.is_empty() or seeds.size() == side * side: return
	var bounds = Rect2i(0, 0, side, side)
	for p in seeds:
		for normal in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			for step in range(1, 4):
				var at = p + normal * step
				if not bounds.has_point(at): break
				var i = at.y * side + at.x
				if wash[i] or profile[i] == 1 or tile.get_pixelv(at) == water: break
				profile[i] = maxi(profile[i], (4 - step) * 16)

static func _bank_faces(face: Image, ranks: Dictionary) -> PackedByteArray:
	# Derive orientation from the original bank stencil, not the final mud or
	# sand pigment. A flat brown material must never be mistaken for a cliff.
	var side = face.get_width()
	var result = PackedByteArray()
	result.resize(side * side)
	for y in range(side):
		for x in range(side): result[y * side + x] = int(ranks.has(face.get_pixel(x, y)))
	return result

static func _rim_distances(face: Image, water: Color) -> PackedByteArray:
	# Sixteen authored silhouettes share this tiny compilation stencil. Integer
	# distances follow the rounded pixel outline; there is no runtime shader rim
	# or new terrain cell type, and no filtering can leak wash into meadow grass.
	var side = face.get_width()
	var sources: Array[Vector2i] = []
	for y in range(side):
		for x in range(side):
			if face.get_pixel(x, y) == water:
				sources.append(Vector2i(x, y))
	var result = PackedByteArray()
	result.resize(side * side)
	result.fill(255)
	for y in range(side):
		for x in range(side):
			for source in sources:
				result[y * side + x] = mini(result[y * side + x], Vector2i(x, y).distance_squared_to(source))
	return result

static func _material_tile(materials: Array, borders: TerrainTransitionMasks, variant: int) -> PackedByteArray:
	# Grass is the painted backing when present. Otherwise use a participating
	# dry material, so sand/mud joins cannot expose fictitious grass speckles.
	var backing = Surface.GRASS if Surface.GRASS in materials else (Surface.MUD if Surface.MUD in materials else Surface.SAND)
	return borders.compose(materials, DRY_LAYERS, backing, variant)
