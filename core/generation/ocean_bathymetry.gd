class_name OceanBathymetry
extends RefCounted

# Height units are shared with island uplifts. Large integer coordinates never
# enter floating-point noise: lattice hashes interpolate small local offsets.
# Shelves have compact support, so atlas queries need only the grid halo.
const GRID = 16
var _seed: int
var _arches: Array
var _grid: Dictionary = {}
var _shelf_fields: Dictionary = {}

func _init(seed_value: int, arches: Array):
	_seed = seed_value
	_arches = arches
	for arch in arches:
		var field = FastNoiseLite.new()
		field.seed = arch.seed ^ 0x5348454c
		field.frequency = 1.0 / 480.0
		field.fractal_octaves = 3
		_shelf_fields[arch.id] = field

func sample(cell: Vector2i) -> float:
	var address = Vector2i(WorldTypes.floor_div(cell.x, GRID), WorldTypes.floor_div(cell.y, GRID))
	var t = Vector2(cell - address * GRID) / GRID
	return lerpf(lerpf(_sample_grid(address), _sample_grid(address + Vector2i.RIGHT), t.x),
		lerpf(_sample_grid(address + Vector2i.DOWN), _sample_grid(address + Vector2i.ONE), t.x), t.y)

func _sample_grid(address: Vector2i) -> float:
	if not _grid.has(address):
		_grid[address] = _height(address * GRID)
	return _grid[address]

func _noise(cell: Vector2i, span: int, salt: int) -> float:
	var address = Vector2i(WorldTypes.floor_div(cell.x, span), WorldTypes.floor_div(cell.y, span))
	var t = Vector2(cell - address * span) / float(span)
	t = t * t * (Vector2.ONE * 3.0 - t * 2.0)
	return lerpf(lerpf(_hash(address, salt), _hash(address + Vector2i.RIGHT, salt), t.x),
		lerpf(_hash(address + Vector2i.DOWN, salt), _hash(address + Vector2i.ONE, salt), t.x), t.y)

func _hash(address: Vector2i, salt: int) -> float:
	return float(WorldTypes.coordinate_hash(address.x, address.y, _seed ^ salt) & 65535) / 65535.0

func _height(cell: Vector2i) -> float:
	# Basins vary over several geographic scales. Warped contour bands form
	# long submarine ridges and narrower troughs, rather than scattered pits.
	var warp = Vector2(_noise(cell, 8192, 31) - 0.5, _noise(cell, 8192, 73) - 0.5) * 1800.0
	var warped = cell + Vector2i(warp.round())
	var basin = 850.0 + _noise(cell, 16384, 101) * 800.0 + _noise(cell, 4096, 211) * 240.0
	var ridge = pow(maxf(0.0, 1.0 - absf(_noise(warped, 4096, 307) - 0.5) * 7.0), 2.0) * 420.0
	var trench = pow(maxf(0.0, 1.0 - absf(_noise(warped, 8192, 419) - 0.43) * 18.0), 3.0) * 360.0
	var height = -basin + ridge - trench + (_noise(cell, 256, 521) - 0.5) * 28.0
	for arch in _arches:
		var local = Vector2(cell - arch.center)
		var falloff = 1.0 - smoothstep(OceanAtlas.REACH - 700.0, OceanAtlas.REACH, local.length())
		if falloff <= 0.0:
			continue
		var field: FastNoiseLite = _shelf_fields[arch.id]
		var point = local + Vector2(field.get_noise_2dv(local), field.get_noise_2d(local.x + 1731.0, local.y - 517.0)) * 170.0
		var distance = INF
		for ridge_line in arch.ridges:
			for index in range(ridge_line.size() - 1):
				distance = minf(distance, _segment_distance(point, ridge_line[index], ridge_line[index + 1]))
		# A shallow platform, a distinct shelf break, then a smooth slope into
		# the basin. Noise bends the break and cuts channels across the platform.
		var shelf = (1.0 - smoothstep(0.55, 1.9, distance / arch.shelf_width)) * falloff
		var channels = pow(absf(field.get_noise_2dv(local * 1.7)), 1.5) * 100.0
		var platform = -45.0 - absf(field.get_noise_2dv(local * 0.6)) * 45.0 - channels
		height = lerpf(height, maxf(height, platform), shelf)
	return minf(height, -1.0)

static func _segment_distance(point: Vector2, first: Vector2, last: Vector2) -> float:
	var axis = last - first
	var t = clampf((point - first).dot(axis) / maxf(axis.length_squared(), 0.001), 0.0, 1.0)
	return point.distance_to(first + axis * t)
