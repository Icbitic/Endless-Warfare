class_name RoadRoutePlanner
extends RefCounted

# Worker-owned land routing. Complete routes must succeed before painting;
# separate islands never create a crossing or partial approach roads.
const ENTRANCE_RUN = 3
const MAX_ROUTE_LENGTH = 768
const MAX_SEARCH_CELLS = 262144
const TOTAL_SEARCH_CELLS = 6 * 1024 * 1024
var search_cells: int = 0
var _world: WorldData
var _context: TerrainGenerationContext
var _blocked: Dictionary[Vector2i, bool] = {}
var _roads: Dictionary[Vector2i, bool] = {}
var _ground: Dictionary[int, bool] = {}
var _noise: FastNoiseLite

func _init(world: WorldData, context: TerrainGenerationContext):
	_world = world
	_context = context
	_noise = context.noise(35, 28.0)
	for tile in range(world.content.count()):
		if world.content.layer_for(tile) == WorldTypes.Layer.TERRAIN:
			_ground[tile] = world.content.flag(tile, "walkable") and world.content.flag(tile, "supports_objects")
	for site in context.ruins:
		reserve(site.bounds)
	for farm in context.farms:
		reserve(farm.bounds)
	for coords in world.chunks:
		for local in world.chunks[coords].objects:
			var pos = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			if local.z == WorldTypes.Layer.PATH:
				_roads[pos] = true
			else:
				_blocked[pos] = true

func reserve(area: Rect2i) -> void:
	# Later settlement features can reserve complete footprints after painting.
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			_blocked[Vector2i(x, y)] = true

func plan_connection(first: Dictionary, second: Dictionary) -> Array[Vector2i]:
	var first_island = _context.island_at(first.position)
	if first_island < 0 or first_island != _context.island_at(second.position):
		return []
	return _land_route(first, second)

func paint(route: Array[Vector2i]) -> int:
	var added = 0
	for pos in route:
		if not _roads.has(pos):
			_world.set_cell(pos.x, pos.y, WorldTypes.Layer.PATH, WorldTypes.Tile.DIRT_ROAD)
			_roads[pos] = true
			added += 1
	return added

func _land_route(first: Dictionary, second: Dictionary) -> Array[Vector2i]:
	var start: Vector2i = first.position
	var end: Vector2i = second.position
	var gates = {start: true, end: true}
	var from_port: Vector2i = start + first.direction * ENTRANCE_RUN
	var to_port: Vector2i = end + second.direction * ENTRANCE_RUN
	var best: Array[Vector2i] = []
	var best_cost = INF
	# Tangents follow the two doors. Clear routes use a continuous
	# curve directly; constrained routes use a bounded cardinal A* search.
	for fraction in [0.28, 0.45, 0.15]:
		var handle = clampf(Vector2(from_port).distance_to(Vector2(to_port)) * fraction, 6.0, 36.0)
		var middle = TrailCurve.cubic(Vector2(from_port), Vector2(from_port) + Vector2(first.direction) * handle,
			Vector2(to_port) + Vector2(second.direction) * handle, Vector2(to_port))
		var route = _join(start, end, first.direction, second.direction, middle)
		if _valid(route, gates):
			var cost = _cost(route)
			if cost < best_cost:
				best = route
				best_cost = cost
	if not best.is_empty():
		return best
	for margin in [24, 64, 128]:
		var middle = _search(from_port, to_port, first.direction, second.direction, margin)
		if middle.is_empty():
			continue
		var route = _join(start, end, first.direction, second.direction, _smooth(middle, first.direction, second.direction))
		if _valid(route, gates):
			return route
		# Keep a complete valid route when a narrow passage cannot be rounded.
		route = _join(start, end, first.direction, second.direction, middle)
		if _valid(route, gates):
			return route
	return []

func _allowed(pos: Vector2i, gates: Dictionary = {}) -> bool:
	if not _world.contains(pos) or _context.reserved(pos, 8) or (_blocked.has(pos) and not gates.has(pos)):
		return false
	if not _context.is_land(pos.x, pos.y) or not _ground.get(_world.get_cell(pos.x, pos.y, 0), false):
		return false
	if gates.has(pos):
		return true
	for offset in TerrainGenerationContext.NEIGHBORS:
		if not _context.is_land(pos.x + offset.x, pos.y + offset.y):
			return false
	return true

func _valid(route: Array[Vector2i], gates: Dictionary) -> bool:
	if route.size() < 2 or route.size() - 1 > MAX_ROUTE_LENGTH:
		return false
	var visited: Dictionary[Vector2i, bool] = {}
	for index in range(route.size()):
		var pos = route[index]
		if visited.has(pos) or not _allowed(pos, gates):
			return false
		if index > 0 and _manhattan(pos - route[index - 1]) != 1:
			return false
		visited[pos] = true
		if _widens(pos, visited):
			return false
	return true

func _widens(pos: Vector2i, proposed: Dictionary) -> bool:
	# Three-arm junctions are allowed; adjacent parallel strips must never form
	# two-by-two paving. Check against this route and the existing road network.
	for y in range(-1, 1):
		for x in range(-1, 1):
			var corner = pos + Vector2i(x, y)
			if _occupied(corner, proposed) and _occupied(corner + Vector2i.RIGHT, proposed) \
				and _occupied(corner + Vector2i.DOWN, proposed) and _occupied(corner + Vector2i.ONE, proposed):
				return true
	return false

func _occupied(pos: Vector2i, proposed: Dictionary) -> bool:
	return proposed.has(pos) or _roads.has(pos)

func _search(start: Vector2i, end: Vector2i, first_direction: Vector2i, second_direction: Vector2i, margin: int) -> Array[Vector2i]:
	var region = Rect2i(start, Vector2i.ONE).expand(end).grow(margin).intersection(Rect2i(0, 0, _context.size, _context.size))
	var area = region.size.x * region.size.y
	if area > MAX_SEARCH_CELLS or search_cells + area > TOTAL_SEARCH_CELLS:
		return []
	search_cells += area
	var grid = AStarGrid2D.new()
	grid.region = region
	grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_NEVER
	grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_MANHATTAN
	grid.update()
	for y in range(region.position.y, region.end.y):
		for x in range(region.position.x, region.end.x):
			var pos = Vector2i(x, y)
			if not _allowed(pos) or (not _roads.has(pos) and _widens(pos, {pos: true})):
				grid.set_point_solid(pos)
			else:
				grid.set_point_weight_scale(pos, _cell_cost(pos))
	# Do not search backwards through the stems that will be joined afterwards.
	for index in range(1, ENTRANCE_RUN + 1):
		for pos in [start - first_direction * index, end - second_direction * index]:
			if region.has_point(pos):
				grid.set_point_solid(pos)
	if grid.is_point_solid(start) or grid.is_point_solid(end):
		return []
	var result: Array[Vector2i] = []
	for point in grid.get_point_path(start, end):
		result.append(Vector2i(point))
	return result

func _smooth(route: Array[Vector2i], first_direction: Vector2i, second_direction: Vector2i) -> Array[Vector2i]:
	var points: Array[Vector2i] = [route[0]]
	var current = 0
	while current < route.size() - 1:
		var next = mini(route.size() - 1, current + 96)
		while next > current + 1 and not _clear(TrailCurve.line(route[current], route[next])):
			next -= 1
		points.append(route[next])
		current = next
	var result: Array[Vector2i] = []
	for index in range(points.size() - 1):
		var start = Vector2(points[index])
		var end = Vector2(points[index + 1])
		var forward = Vector2(first_direction) if index == 0 else Vector2(points[index + 1] - points[index - 1]).normalized()
		var backward = Vector2(second_direction) if index == points.size() - 2 else Vector2(points[index] - points[index + 2]).normalized()
		var segment: Array[Vector2i] = []
		for fraction in [0.3, 0.15, 0.0]:
			var handle = minf(12.0, start.distance_to(end) * fraction)
			segment = TrailCurve.cubic(start, start + forward * handle, end + backward * handle, end)
			if _clear(segment):
				break
		if not _clear(segment):
			return route
		_append(result, segment)
	return result

func _clear(route: Array[Vector2i]) -> bool:
	for pos in route:
		if not _allowed(pos):
			return false
	return true

func _join(start: Vector2i, end: Vector2i, first_direction: Vector2i, second_direction: Vector2i, middle: Array[Vector2i]) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for index in range(ENTRANCE_RUN):
		result.append(start + first_direction * index)
	_append(result, middle)
	for index in range(ENTRANCE_RUN - 1, -1, -1):
		result.append(end + second_direction * index)
	return result

func _append(result: Array[Vector2i], segment: Array[Vector2i]) -> void:
	for pos in segment:
		if result.is_empty() or result[-1] != pos:
			result.append(pos)

func _cost(route: Array[Vector2i]) -> float:
	var total = 0.0
	for pos in route:
		total += _cell_cost(pos)
	return total

func _cell_cost(pos: Vector2i) -> float:
	if _roads.has(pos):
		return 1.0
	var wet = _world.get_cell(pos.x, pos.y, 0) == WorldTypes.Tile.MUD
	return 1.1 + (0.65 if wet else 0.0) + (_noise.get_noise_2d(pos.x, pos.y) + 1.0) * 0.08

func _manhattan(delta: Vector2i) -> int:
	return absi(delta.x) + absi(delta.y)
