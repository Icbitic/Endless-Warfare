class_name SeabedTiles
extends RefCounted

# Static presentation materials selected from broad bathymetry and basin type.
# Each byte addresses a four-corner tile: 3^4 combinations fit in one R8 texel.
enum Substrate { SAND, SILT, STONE }
const FIELD_SIZE = WorldTypes.CHUNK_SIZE + 1
const ATLAS_COLUMNS = 9
const TILE_COUNT = 81
const SAMPLE_STEP = 4
const SAMPLE_RADIUS = 2
const COARSE_SIZE = WorldTypes.CHUNK_SIZE / SAMPLE_STEP + 3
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

static func build(surface: PackedByteArray, elevations: PackedFloat32Array, ponds: PackedByteArray, coords: Vector2i, seed_value: int) -> PackedByteArray:
	# Sediment follows broad bathymetry, not each cell's noisy derivative. Sample
	# a world-aligned four-cell lattice through a five-cell water-only kernel.
	# Both the filter and its bank extension fit the existing 17-cell mesh halo.
	var ocean_depth = _depth_grid(elevations, ponds, 0)
	var pond_depth = _depth_grid(elevations, ponds, 1) if ponds.has(1) else PackedFloat32Array()
	var corners = PackedByteArray()
	corners.resize(WaterSurfaceBuilder.FIELD_SIZE * WaterSurfaceBuilder.FIELD_SIZE)
	var origin = coords * WorldTypes.CHUNK_SIZE - Vector2i.ONE
	for y in range(WaterSurfaceBuilder.FIELD_SIZE):
		for x in range(WaterSurfaceBuilder.FIELD_SIZE):
			var index = y * WaterSurfaceBuilder.FIELD_SIZE + x
			var pond = surface[index * 4 + 2] > 127
			var grid = pond_depth if pond and not pond_depth.is_empty() else ocean_depth
			var coarse = Vector2i((x + SAMPLE_STEP - 1) / SAMPLE_STEP, (y + SAMPLE_STEP - 1) / SAMPLE_STEP)
			var fraction = Vector2((x + SAMPLE_STEP - 1) % SAMPLE_STEP, (y + SAMPLE_STEP - 1) % SAMPLE_STEP) / SAMPLE_STEP
			var base = coarse.y * COARSE_SIZE + coarse.x
			var depth = lerpf(lerpf(grid[base], grid[base + 1], fraction.x),
				lerpf(grid[base + COARSE_SIZE], grid[base + COARSE_SIZE + 1], fraction.x), fraction.y)
			var variation = _variation(origin + Vector2i(x, y), seed_value)
			if pond:
				corners[index] = Substrate.STONE if depth > 2.5 and variation > 0.62 else Substrate.SILT
			elif depth < 12.0 + variation * 2.0:
				corners[index] = Substrate.SAND
			elif depth < 32.0 + variation * 4.0:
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

static func _depth_grid(elevations: PackedFloat32Array, ponds: PackedByteArray, body: int) -> PackedFloat32Array:
	var result = PackedFloat32Array()
	result.resize(COARSE_SIZE * COARSE_SIZE)
	var size = WaterSurfaceBuilder.INPUT_SIZE
	for y in range(COARSE_SIZE):
		for x in range(COARSE_SIZE):
			var center = Vector2i(x, y) * SAMPLE_STEP + Vector2i.ONE * (WaterSurfaceBuilder.HALO - SAMPLE_STEP)
			var total = 0.0
			var weight = 0.0
			for dy in range(-SAMPLE_RADIUS, SAMPLE_RADIUS + 1):
				for dx in range(-SAMPLE_RADIUS, SAMPLE_RADIUS + 1):
					var index = (center.y + dy) * size + center.x + dx
					if elevations[index] >= 0.0 or ponds[index] != body:
						continue
					var amount = (SAMPLE_RADIUS + 1 - absi(dx)) * (SAMPLE_RADIUS + 1 - absi(dy))
					total -= elevations[index] * amount
					weight += amount
			if weight > 0.0:
				result[y * COARSE_SIZE + x] = total / weight
				continue
			# Carry actual underwater depth onto dry bank corners, without zero
			# height land samples creating a fictitious shallow apron at a cliff.
			var nearest = 129
			var depth = 2.5 if body == 1 else WaterSurfaceBuilder.MAX_DEPTH
			for dy in range(-8, 9):
				for dx in range(-8, 9):
					var distance = dx * dx + dy * dy
					if distance >= nearest:
						continue
					var index = (center.y + dy) * size + center.x + dx
					if elevations[index] < 0.0 and ponds[index] == body:
						nearest = distance
						depth = -elevations[index]
			result[y * COARSE_SIZE + x] = depth
	return result

static func _variation(cell: Vector2i, seed_value: int) -> float:
	# Integer lattice first: adjacent distant cells keep their precision. This
	# coherent patch input never depends on loading order or the render origin.
	var lattice = Vector2i(WorldTypes.floor_div(cell.x, 32), WorldTypes.floor_div(cell.y, 32))
	var local = Vector2(cell - lattice * 32) / 32.0
	local = local * local * (Vector2.ONE * 3.0 - local * 2.0)
	var a = WorldTypes.coordinate_hash(lattice.x, lattice.y, seed_value + 8731) / 2147483647.0
	var b = WorldTypes.coordinate_hash(lattice.x + 1, lattice.y, seed_value + 8731) / 2147483647.0
	var c = WorldTypes.coordinate_hash(lattice.x, lattice.y + 1, seed_value + 8731) / 2147483647.0
	var d = WorldTypes.coordinate_hash(lattice.x + 1, lattice.y + 1, seed_value + 8731) / 2147483647.0
	return lerpf(lerpf(a, b, local.x), lerpf(c, d, local.x), local.y)

static func compile() -> Image:
	# Flat, rounded eight-pixel tiles follow the land's dual-grid grammar. The
	# terrain's shaded vertical faces are not appropriate for a flat seabed.
	# Nearest sampling keeps the material IDs categorical. Two fixed palette
	# steps soften their joins without adding a third substrate or alpha blur.
	# R: material, G: rounded sand-mask distance (also used by beach wash),
	# B/A: adjacent material and a discrete painted transition weight.
	var atlas = Image.create(ATLAS_COLUMNS * 8, ATLAS_COLUMNS * 8, false, Image.FORMAT_RGBA8)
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
					var background = Substrate.STONE if Substrate.STONE in materials else Substrate.SILT
					var samples = PackedByteArray()
					samples.resize(12 * 12)
					for y in range(12):
						for x in range(12):
							samples[y * 12 + x] = _material(Vector2(x - 1.5, y - 1.5), sand, silt, background)
					for y in range(8):
						for x in range(8):
							var point = Vector2(x + 0.5, y + 0.5)
							var material = samples[(y + 2) * 12 + x + 2]
							var other = material
							var nearest = 5
							for offset: Vector2i in TRANSITION_OFFSETS:
								var neighbour = samples[(y + 2 + offset.y) * 12 + x + 2 + offset.x]
								if neighbour != material:
									nearest = offset.length_squared()
									other = neighbour
									break
							var transition = 0.5 if nearest == 1 else (0.25 if nearest < 5 else 0.0)
							atlas.set_pixelv(origin + Vector2i(x, y), Color(material / 2.0, clampf(0.5 + _rounded_distance(sand, point) / 16.0, 0.0, 1.0), other / 2.0, transition))
	return atlas

static func _material(point: Vector2, sand: int, silt: int, background: int) -> int:
	point += PixelTerrainEdge.offset(point)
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
