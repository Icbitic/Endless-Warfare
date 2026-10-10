class_name SeabedTiles
extends RefCounted

# Static presentation materials, independent of simulation depth and bank type.
# Each byte addresses a four-corner tile: 3^4 combinations fit in one R8 texel.
enum Substrate { SAND, SILT, STONE }
const FIELD_SIZE = WorldTypes.CHUNK_SIZE + 1
const ATLAS_COLUMNS = 9
const TILE_COUNT = 81
static var _texture: Texture2D

static func texture() -> Texture2D:
	# TileVisuals calls this on the main thread; workers only call build().
	if not _texture:
		_texture = ImageTexture.create_from_image(compile())
	return _texture

static func key(a: int, b: int, c: int, d: int) -> int:
	return a + b * 3 + c * 9 + d * 27

static func build(surface: PackedByteArray, coords: Vector2i, seed_value: int) -> PackedByteArray:
	var corners = PackedByteArray()
	corners.resize(WaterSurfaceBuilder.FIELD_SIZE * WaterSurfaceBuilder.FIELD_SIZE)
	var origin = coords * WorldTypes.CHUNK_SIZE - Vector2i.ONE
	for y in range(WaterSurfaceBuilder.FIELD_SIZE):
		for x in range(WaterSurfaceBuilder.FIELD_SIZE):
			var index = y * WaterSurfaceBuilder.FIELD_SIZE + x
			var depth = pow(surface[index * 4] / 255.0, 2.0) * WaterSurfaceBuilder.MAX_DEPTH
			var slope = surface[index * 4 + 3] / 255.0 * 4.0
			var variation = _variation(origin + Vector2i(x, y), seed_value)
			if surface[index * 4 + 2] > 127:
				corners[index] = Substrate.STONE if depth > 2.5 and variation > 0.52 else Substrate.SILT
			elif depth < 10.0 + variation * 4.0 and (depth < 3.0 or slope < 1.6):
				corners[index] = Substrate.SAND
			elif depth < 28.0 + variation * 8.0 and slope < 2.8:
				corners[index] = Substrate.SILT
			else:
				corners[index] = Substrate.STONE
	var result = PackedByteArray()
	result.resize(FIELD_SIZE * FIELD_SIZE)
	for y in range(FIELD_SIZE):
		for x in range(FIELD_SIZE):
			var index = y * WaterSurfaceBuilder.FIELD_SIZE + x
			result[y * FIELD_SIZE + x] = key(corners[index], corners[index + 1],
				corners[index + WaterSurfaceBuilder.FIELD_SIZE], corners[index + WaterSurfaceBuilder.FIELD_SIZE + 1])
	return result

static func _variation(cell: Vector2i, seed_value: int) -> float:
	# Integer lattice first: adjacent distant cells keep their precision. This
	# coherent patch input never depends on loading order or the render origin.
	var lattice = Vector2i(WorldTypes.floor_div(cell.x, 8), WorldTypes.floor_div(cell.y, 8))
	var local = Vector2(cell - lattice * 8) / 8.0
	local = local * local * (Vector2.ONE * 3.0 - local * 2.0)
	var a = WorldTypes.coordinate_hash(lattice.x, lattice.y, seed_value + 8731) / 2147483647.0
	var b = WorldTypes.coordinate_hash(lattice.x + 1, lattice.y, seed_value + 8731) / 2147483647.0
	var c = WorldTypes.coordinate_hash(lattice.x, lattice.y + 1, seed_value + 8731) / 2147483647.0
	var d = WorldTypes.coordinate_hash(lattice.x + 1, lattice.y + 1, seed_value + 8731) / 2147483647.0
	return lerpf(lerpf(a, b, local.x), lerpf(c, d, local.x), local.y)

static func compile() -> Image:
	# Flat, rounded eight-pixel tiles follow the land's dual-grid grammar. The
	# terrain's shaded vertical faces are not appropriate for a flat seabed.
	# Nearest sampling cannot introduce blended or unrequested third materials.
	var masks: Array[PackedByteArray] = []
	for corners in range(16):
		var mask = PackedByteArray()
		for y in range(8):
			for x in range(8):
				mask.append(int(_rounded_corner(corners, Vector2(x + 0.5, y + 0.5))))
		masks.append(mask)
	var atlas = Image.create(ATLAS_COLUMNS * 8, ATLAS_COLUMNS * 8, false, Image.FORMAT_R8)
	for d in range(3):
		for c in range(3):
			for b in range(3):
				for a in range(3):
					var materials = [a, b, c, d]
					var id = key(a, b, c, d)
					var origin = Vector2i(id % ATLAS_COLUMNS, id / ATLAS_COLUMNS) * 8
					var sand = 0
					var silt = 0
					for bit in range(4):
						sand |= int(materials[bit] == Substrate.SAND) << bit
						silt |= int(materials[bit] == Substrate.SILT) << bit
					for y in range(8):
						for x in range(8):
							var material = Substrate.STONE if Substrate.STONE in materials else Substrate.SILT
							if silt != 0 and masks[silt][y * 8 + x] != 0:
								material = Substrate.SILT
							if sand != 0 and masks[sand][y * 8 + x] != 0:
								material = Substrate.SAND
							atlas.set_pixelv(origin + Vector2i(x, y), Color(material / 2.0, 0, 0))
	return atlas

static func _rounded_corner(corners: int, point: Vector2) -> bool:
	if corners == 0: return false
	if corners == 15: return true
	if corners == 3: return point.y < 4.0
	if corners == 12: return point.y >= 4.0
	if corners == 5: return point.x < 4.0
	if corners == 10: return point.x >= 4.0
	var count = 0
	for bit in range(4):
		count += int((corners & (1 << bit)) != 0)
	for bit in range(4):
		var present = (corners & (1 << bit)) != 0
		var center = Vector2((bit % 2) * 8, (bit / 2) * 8)
		var inside = point.distance_squared_to(center) < 16.0
		if count == 3 and not present:
			return not inside
		if count < 3 and present and inside:
			return true
	return false
