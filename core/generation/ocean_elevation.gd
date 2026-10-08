class_name OceanElevation
extends RefCounted

# World coordinates are subtracted as integers before conversion to Vector2.
# Broad bathymetry is sampled on a globally anchored grid; interpolation is
# identical on both sides of a storage boundary, including negative addresses.
const GRID = 16
var arches: Array
var seed_value: int
var _grid: Dictionary = {}
var _fields: Dictionary = {}
var _ocean: FastNoiseLite

func _init(seed_number: int, features: Array):
	seed_value = seed_number
	arches = features
	_ocean = _noise(seed_value, 0.12, 2)
	for arch in arches:
		for recipe in arch.islands:
			_fields[recipe.id] = _feature(recipe)

static func _noise(seed_number: int, frequency: float, octaves: int = 3) -> FastNoiseLite:
	var result = FastNoiseLite.new()
	result.seed = seed_number
	result.frequency = frequency
	result.fractal_octaves = octaves
	return result

func seabed(cell: Vector2i) -> float:
	var grid = Vector2i(WorldTypes.floor_div(cell.x, GRID), WorldTypes.floor_div(cell.y, GRID))
	var t = Vector2(cell - grid * GRID) / GRID
	return lerpf(lerpf(_sample_grid(grid), _sample_grid(grid + Vector2i.RIGHT), t.x),
		lerpf(_sample_grid(grid + Vector2i.DOWN), _sample_grid(grid + Vector2i.ONE), t.x), t.y)

func _sample_grid(address: Vector2i) -> float:
	if _grid.has(address):
		return _grid[address]
	# Hash-addressed low frequency noise avoids passing huge coordinates to FNL.
	var macro = Vector2i(WorldTypes.floor_div(address.x, 256), WorldTypes.floor_div(address.y, 256))
	var t = Vector2(address - macro * 256) / 256.0
	t = t * t * (Vector2.ONE * 3.0 - t * 2.0)
	var waves = lerpf(lerpf(_deep(macro), _deep(macro + Vector2i.RIGHT), t.x),
		lerpf(_deep(macro + Vector2i.DOWN), _deep(macro + Vector2i.ONE), t.x), t.y)
	var height = -420.0 - waves * 240.0
	var cell = address * GRID
	for arch in arches:
		var local = Vector2(cell - arch.center)
		var distance = 100000.0
		for ridge in arch.ridges:
			for index in range(ridge.size() - 1):
				distance = minf(distance, _segment_distance(local, ridge[index], ridge[index + 1]))
		var shelf = exp(-pow(distance / arch.shelf_width, 2.0) * 0.75)
		shelf *= 1.0 - smoothstep(OceanAtlas.REACH - 600.0, OceanAtlas.REACH, local.length())
		var shallow = -35.0 - absf(_ocean.get_noise_2dv(local / 80.0)) * 22.0
		height = maxf(height, lerpf(-660.0, shallow, shelf))
	_grid[address] = height
	return height

func _deep(address: Vector2i) -> float:
	var value = WorldTypes.coordinate_hash(address.x, address.y, seed_value)
	return float(value & 65535) / 65535.0

static func _segment_distance(point: Vector2, first: Vector2, last: Vector2) -> float:
	var axis = last - first
	var t = clampf((point - first).dot(axis) / maxf(axis.length_squared(), 0.001), 0.0, 1.0)
	return point.distance_to(first + axis * t)

func _feature(recipe: Dictionary) -> Dictionary:
	var rng = OceanAtlas.random_for(recipe.seed, Vector2i.ZERO, "uplift-v1")
	var points: Array[Vector4] = []
	var r: float = recipe.radius
	var bend = rng.randf_range(-0.23, 0.23) * r
	var length_scale = rng.randf_range(0.72, 1.12)
	var width_scale = rng.randf_range(0.8, 1.3)
	for index in range(5):
		var t = (index - 2) / 2.0
		points.append(Vector4(t * r * 0.48 * length_scale, sin(t * PI * 0.75) * bend,
			r * rng.randf_range(0.26, 0.4) * width_scale, rng.randf_range(0.85, 1.2)))
	points[2].x = 0.0
	points[2].y = 0.0
	var ridges: Array = [points]
	for index in range(rng.randi_range(0, 3)):
		var branch: Array[Vector4] = [points[rng.randi_range(1, 3)]]
		var side = -1.0 if (index % 2 == 0) == (rng.randf() < 0.5) else 1.0
		var extension = rng.randf_range(0.3, 0.65)
		branch.append(Vector4(r * rng.randf_range(-0.25, 0.3), r * side * extension * 0.55, r * rng.randf_range(0.19, 0.29), 0.95))
		branch.append(Vector4(r * rng.randf_range(-0.45, 0.45), r * side * extension, r * rng.randf_range(0.14, 0.24), 0.8))
		ridges.append(branch)
	return {"ridges": ridges, "warp": _noise(recipe.seed, 1.0 / maxf(20.0, r * 0.85), 2),
		"detail": _noise(recipe.seed ^ 74293, 1.0 / maxf(8.0, r * 0.12), 2),
		"amplitude": absf(seabed(recipe.center)) + rng.randf_range(65.0, 105.0)}

func height(cell: Vector2i, recipe: Dictionary) -> float:
	var field: Dictionary = _fields[recipe.id]
	var point = Vector2(cell - recipe.center).rotated(-recipe.angle)
	var r: float = recipe.radius
	var warp: FastNoiseLite = field.warp
	point += Vector2(warp.get_noise_2dv(point), warp.get_noise_2d(point.x + 497.0, point.y - 179.0)) * r * 0.09
	var uplift = 0.0
	for ridge in field.ridges:
		for index in range(ridge.size() - 1):
			var first: Vector4 = ridge[index]
			var last: Vector4 = ridge[index + 1]
			var a = Vector2(first.x, first.y)
			var b = Vector2(last.x, last.y)
			var axis = b - a
			var t = clampf((point - a).dot(axis) / maxf(axis.length_squared(), 0.001), 0.0, 1.0)
			var width = lerpf(first.z, last.z, t)
			var distance = point.distance_to(a + axis * t) / width
			var kernel = pow(maxf(0.0, 1.0 - distance * distance), 2.0)
			uplift = maxf(uplift, kernel * lerpf(first.w, last.w, t))
	var edge = 1.0 - smoothstep(0.79, 0.96, Vector2(cell - recipe.center).length() / r)
	var variation = field.detail.get_noise_2dv(point) * minf(12.0, r * 0.09)
	return seabed(cell) + (field.amplitude * uplift + variation * minf(uplift * 3.0, 1.0)) * edge
