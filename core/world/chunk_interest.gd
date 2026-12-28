class_name ChunkInterest
extends RefCounted

# One ordered working set drives both network demand and mesh admission. Every
# selected mesh owns its complete neighbour dependency, including at map edges.
const HALO = [Vector2i.ZERO, Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN,
	Vector2i(-1, -1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(1, 1)]
const LOOKAHEAD_SECONDS = 0.9
const MAX_LEAD = 4
var view = Rect2i()
var meshes: Array[Vector2i] = []
var terrain: Array[Vector2i] = []
var mesh_set: Dictionary[Vector2i, int] = {}
var terrain_set: Dictionary[Vector2i, bool] = {}
var lead = Vector2i.ZERO
var revision = 0
var _last_center = Vector2i.ZERO
var _velocity = Vector2.ZERO
var _size_velocity = Vector2.ZERO
var _last_size = Vector2i.ZERO
var zoom_lead = Vector2i.ZERO
var _mesh_limit = 0
var _terrain_limit = 0
var _initialized = false

func reset() -> void:
	revision += 1
	_initialized = false
	_velocity = Vector2.ZERO
	_size_velocity = Vector2.ZERO
	zoom_lead = Vector2i.ZERO
	view = Rect2i()
	meshes.clear()
	terrain.clear()
	mesh_set.clear()
	terrain_set.clear()

func update(cells: Rect2i, world: WorldData, mesh_limit: int, terrain_limit: int, delta: float = 0.0) -> bool:
	var center = cells.get_center()
	# The overview releases detail with a zero-sized demand. Returning to
	# native terrain has no preceding field of view to extrapolate from.
	if not cells.has_area() or not view.has_area():
		_velocity = Vector2.ZERO
		_size_velocity = Vector2.ZERO
	elif _initialized and delta > 0.0:
		var travel = center - _last_center
		# A jump beyond the current view is a new destination. A fixed 512-cell
		# threshold treated a 160-cell jump at close zoom as extreme velocity,
		# requesting a long speculative corridor instead of the new surroundings.
		var jump_limit = clampi(maxi(cells.size.x,cells.size.y),WorldTypes.CHUNK_SIZE,512)
		if travel.length_squared() > jump_limit*jump_limit:
			_velocity = Vector2.ZERO
			_size_velocity = Vector2.ZERO
		else:
			_velocity = _velocity.lerp(Vector2(travel) / delta, 1.0 - exp(-delta * 6.0))
			var growth = Vector2(cells.size - _last_size) / delta
			_size_velocity = _size_velocity.lerp(growth,1.0 - exp(-delta * 6.0))
	_last_center = center
	_last_size = cells.size
	var next_lead = Vector2i((_velocity * (LOOKAHEAD_SECONDS / WorldTypes.CHUNK_SIZE)).round()).clamp(-Vector2i.ONE * MAX_LEAD, Vector2i.ONE * MAX_LEAD)
	var next_zoom = Vector2i((_size_velocity.max(Vector2.ZERO) * (0.45 / (2.0 * WorldTypes.CHUNK_SIZE))).round()).clamp(Vector2i.ZERO,Vector2i.ONE * MAX_LEAD)
	var next_view = WorldTypes.chunk_footprint(world.clip_area(cells))
	if _initialized and view == next_view and lead == next_lead and zoom_lead == next_zoom and _mesh_limit == mesh_limit and _terrain_limit == terrain_limit:
		return false
	_initialized = true
	revision += 1
	view = next_view
	lead = next_lead
	zoom_lead = next_zoom
	_mesh_limit = mesh_limit
	_terrain_limit = terrain_limit
	meshes.clear()
	terrain.clear()
	mesh_set.clear()
	terrain_set.clear()
	if not view.has_area():
		return true
	var predicted = Rect2i(view.position + lead - zoom_lead, view.size + zoom_lead * 2)
	var corridor = view.merge(predicted)
	# A ring of offscreen roots and shadow casters covers the complete view.
	# Motion and zoom extend that ring in the predicted direction. The terrain
	# halo for every admitted mesh adds one more ring of data, without meshes.
	var area = corridor.grow(1)
	var middle = view.get_center()
	# Enumeration stays bounded even for an authoring overview covering a world.
	area = area.intersection(Rect2i(middle - Vector2i.ONE * 12, Vector2i.ONE * 25))
	var halo = area.grow(1)
	var valid = WorldTypes.chunk_footprint(world.clip_area(Rect2i(halo.position * WorldTypes.CHUNK_SIZE, halo.size * WorldTypes.CHUNK_SIZE)))
	area = area.intersection(valid)
	# Vector keys sort lexicographically. Score each candidate once, with
	# the row-major cell index as the final, deterministic tie-break.
	var candidates: Array[Vector4i] = []
	for index in area.get_area():
		var coords = area.position + Vector2i(index % area.size.x, index / area.size.x)
		var ring = 0 if view.has_point(coords) else 1 + distance(coords, corridor)
		candidates.append(Vector4i(ring, distance(coords, predicted), (coords - middle).length_squared(), index))
	candidates.sort()
	var admitted: Array[Vector2i] = []
	var dependencies: Array[Vector2i] = []
	for key in candidates:
		if admitted.size() >= mesh_limit: break
		var coords = area.position + Vector2i(key.w % area.size.x, key.w / area.size.x)
		dependencies.clear()
		for offset: Vector2i in HALO:
			var neighbor = coords + offset
			if not terrain_set.has(neighbor) and valid.has_point(neighbor):
				dependencies.append(neighbor)
		if terrain_set.size() + dependencies.size() > terrain_limit:
			continue
		admitted.append(coords)
		for neighbor in dependencies:
			terrain_set[neighbor] = true
	_order_contributors(cells, admitted)
	return true

func _order_contributors(cells: Rect2i, admitted: Array[Vector2i]) -> void:
	# Keep the admitted sets and their budgets unchanged. Neighbouring roots,
	# casters and the local reveal frontier affect this view too; finish their
	# meshes AND data halos before speculative movement-corridor work.
	var contributors = view.grow(1)
	var order: Array[Vector3i] = []
	for index in admitted.size():
		var coords = admitted[index]
		# An overhanging crown just below the camera precedes a root several
		# cells offscreen. Preserve prediction order beyond that first ring.
		var ring = 0 if view.has_point(coords) else (1 if contributors.has_point(coords) else 2)
		order.append(Vector3i(ring, _cell_distance(coords, cells) if ring == 1 else 0, index))
	order.sort()
	var ordered: Dictionary[Vector2i,bool] = {}
	for index in order.size():
		var coords: Vector2i = admitted[order[index].z]
		meshes.append(coords)
		mesh_set[coords] = index
		for offset: Vector2i in HALO:
			var neighbor = coords+offset
			if terrain_set.has(neighbor) and not ordered.has(neighbor):
				ordered[neighbor] = true
				terrain.append(neighbor)

static func _cell_distance(coords: Vector2i, cells: Rect2i) -> int:
	var origin = coords*WorldTypes.CHUNK_SIZE
	var offset = (origin-cells.end).max(cells.position-origin-Vector2i.ONE*WorldTypes.CHUNK_SIZE).max(Vector2i.ZERO)
	return offset.length_squared()

static func distance(coords: Vector2i, area: Rect2i) -> int:
	var closest = coords.clamp(area.position, area.end - Vector2i.ONE)
	return (coords - closest).length_squared()

static func coverage_fits(cells: Rect2i, world: WorldData, mesh_budget: int, terrain_budget: int) -> bool:
	var footprint = WorldTypes.chunk_footprint(world.clip_area(cells))
	if not footprint.has_area(): return true
	var expanded = Rect2i((footprint.position - Vector2i.ONE) * WorldTypes.CHUNK_SIZE,(footprint.size + Vector2i.ONE * 2) * WorldTypes.CHUNK_SIZE)
	var dependencies = WorldTypes.chunk_footprint(world.clip_area(expanded))
	return footprint.get_area() <= mesh_budget and dependencies.get_area() <= terrain_budget
