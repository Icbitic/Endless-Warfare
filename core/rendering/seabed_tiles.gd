class_name SeabedTiles
extends RefCounted

# Static presentation materials selected from broad bathymetry and basin type.
# Each byte addresses a four-corner tile: 3^4 combinations fit in one R8 texel.
enum Substrate { SAND, SILT, STONE }
const FIELD_SIZE = WorldTypes.CHUNK_SIZE + 1
const ATLAS_COLUMNS = 9
const TILE_COUNT = 81
const TRANSITION_OFFSETS = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN,
	Vector2i(-1, -1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(1, 1),
	Vector2i(-2, 0), Vector2i(2, 0), Vector2i(0, -2), Vector2i(0, 2)]
static var _texture: Texture2D

static func texture() -> Texture2D:
	# TileVisuals calls this on the main thread; workers only call build().
	if not _texture:
		_texture = ImageTexture.create_from_image(compile())
	return _texture

static func key(a: int, b: int, c: int, d: int) -> int:
	return a + b * 3 + c * 9 + d * 27

static func build(surface: PackedByteArray, elevations: PackedFloat32Array, ponds: PackedByteArray) -> PackedByteArray:
	return TerrainKernel.new().seabed_tiles(surface, elevations, ponds)

static func compile() -> Image:
	# Flat, rounded sixteen-pixel tiles follow the land's dual-grid grammar. The
	# terrain's shaded vertical faces are not appropriate for a flat seabed.
	# Nearest sampling keeps the material IDs categorical. Two fixed palette
	# steps soften their joins without adding a third substrate or alpha blur.
	# R: material, G: rounded sand-mask distance,
	# B/A: adjacent material and a discrete painted transition weight.
	var side = WorldTypes.CELL_PIXELS
	var stride = side + 4
	var atlas = Image.create(ATLAS_COLUMNS * side, ATLAS_COLUMNS * side, false, Image.FORMAT_RGBA8)
	for d in range(3):
		for c in range(3):
			for b in range(3):
				for a in range(3):
					var materials = [a, b, c, d]
					var id = key(a, b, c, d)
					var origin = Vector2i(id % ATLAS_COLUMNS, id / ATLAS_COLUMNS) * side
					var sand = 0
					var silt = 0
					for bit in range(4):
						sand |= int(materials[bit] == Substrate.SAND) << bit
						silt |= int(materials[bit] == Substrate.SILT) << bit
					var background = Substrate.STONE if Substrate.STONE in materials else Substrate.SILT
					var samples = PackedByteArray()
					samples.resize(stride * stride)
					for y in range(stride):
						for x in range(stride):
							samples[y * stride + x] = _material(Vector2(x - 1.5, y - 1.5) / WorldTypes.PIXELS_PER_UNIT, sand, silt, background)
					for y in range(side):
						for x in range(side):
							var point = Vector2(x + 0.5, y + 0.5) / WorldTypes.PIXELS_PER_UNIT
							var material = samples[(y + 2) * stride + x + 2]
							var other = material
							var nearest = 5
							for offset: Vector2i in TRANSITION_OFFSETS:
								var neighbour = samples[(y + 2 + offset.y) * stride + x + 2 + offset.x]
								if neighbour != material:
									nearest = offset.length_squared()
									other = neighbour
									break
							var transition = 0.5 if nearest == 1 else (0.25 if nearest < 5 else 0.0)
							atlas.set_pixelv(origin + Vector2i(x, y), Color(material / 2.0, clampf(0.5 + _rounded_distance(sand, point) / 16.0, 0.0, 1.0), other / 2.0, transition))
	return atlas

static func _material(point: Vector2, sand: int, silt: int, background: int) -> int:
	point += PixelTerrainEdge.offset(point) / WorldTypes.PIXELS_PER_UNIT
	if _rounded_distance(sand, point) > 0.0: return Substrate.SAND
	if _rounded_distance(silt, point) > 0.0: return Substrate.SILT
	return background

static func _rounded_distance(corners: int, point: Vector2) -> float:
	if corners == 0: return -8.0
	if corners == 15: return 8.0
	if corners == 3: return 4.0 - point.y
	if corners == 12: return point.y - 4.0
	if corners == 5: return 4.0 - point.x
	if corners == 10: return point.x - 4.0
	var count = 0
	var edge = -8.0
	for bit in range(4):
		count += int((corners & (1 << bit)) != 0)
	for bit in range(4):
		var present = (corners & (1 << bit)) != 0
		var center = Vector2((bit % 2) * 8, (bit / 2) * 8)
		var distance = 4.0 - point.distance_to(center)
		if count == 3 and not present:
			return -distance
		if count < 3 and present:
			edge = maxf(edge, distance)
	return edge
