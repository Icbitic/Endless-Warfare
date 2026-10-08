class_name WorldPathfinder
extends RefCounted

# Demand-built navigation independent of rendered meshes.
# Long-distance routes above this budget require a future hierarchical planner.
const MAX_SEARCH_CELLS = 262144
const MAX_CACHED_REGIONS = 4
var world: WorldData
var _cache: Array[Dictionary] = []

func bind_world(value: WorldData):
	if world and world.cells_changed.is_connected(_invalidate):
		world.cells_changed.disconnect(_invalidate)
		world.region_loaded.disconnect(_region_changed)
		world.region_unloaded.disconnect(_region_changed)
	world = value
	_cache.clear()
	world.cells_changed.connect(_invalidate)
	world.region_loaded.connect(_region_changed)
	world.region_unloaded.connect(_region_changed)

func find_path(start: Vector2i, end: Vector2i) -> Dictionary:
	if not world or not world.contains(start) or not world.contains(end):
		return {"error": ERR_INVALID_PARAMETER, "path": PackedVector2Array()}
	var minimum = start.min(end) - Vector2i.ONE * 16
	var maximum = start.max(end) + Vector2i.ONE * 17
	var region = Rect2i(minimum, maximum - minimum).intersection(Rect2i(0, 0, world.map_size, world.map_size))
	if region.get_area() > MAX_SEARCH_CELLS:
		return {"error": ERR_OUT_OF_MEMORY, "path": PackedVector2Array()}
	if not world.is_area_loaded(region):
		return {"error": ERR_UNAVAILABLE, "path": PackedVector2Array()}
	if not world.is_walkable(start) or not world.is_walkable(end):
		return {"error": ERR_INVALID_PARAMETER, "path": PackedVector2Array()}
	var grid: AStarGrid2D
	for entry in _cache:
		if entry.region == region:
			grid = entry.grid
			break
	if grid == null:
		grid = AStarGrid2D.new()
		grid.region = region
		grid.offset = Vector2(0.5, 0.5)
		grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
		grid.update()
		for y in range(region.position.y, region.end.y):
			for x in range(region.position.x, region.end.x):
				grid.set_point_solid(Vector2i(x, y), not world.is_walkable(Vector2i(x, y)))
		_cache.append({"region": region, "grid": grid})
		if _cache.size() > MAX_CACHED_REGIONS:
			_cache.pop_front()
	var path = grid.get_point_path(start, end)
	return {"error": OK if not path.is_empty() else ERR_CANT_RESOLVE, "path": path}

func _invalidate(positions: Array[Vector2i]):
	for i in range(_cache.size() - 1, -1, -1):
		for position in positions:
			if _cache[i].region.has_point(position):
				_cache.remove_at(i)
				break

func _region_changed(_coords: Vector2i) -> void:
	_cache.clear()
