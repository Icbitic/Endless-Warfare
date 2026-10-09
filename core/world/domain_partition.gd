class_name DomainPartition
extends RefCounted

# Freeze the interior partition before shaping its ocean-facing edge. Build once,
# then serve indexed chunk lookups. All geometry uses local coordinates.
static func create(arch: Dictionary, seed_value: int, complexity: float) -> Dictionary:
	var plan = _flood(arch)
	var coast = DomainEnvelope.coast_mask(arch, plan, seed_value, complexity)
	DomainEnvelope.trim(plan, coast)
	return {"bounds": plan.bounds, "owners": plan.owners, "center": arch.center,
		"statistics": plan.statistics}

static func _flood(arch: Dictionary) -> Dictionary:
	var points = PackedVector2Array()
	var footprints: Array[Rect2i] = []
	var center: Vector2i = arch.center
	var bounds = Rect2i()
	for island in arch.islands:
		var footprint = OceanAtlas._chunk_footprint(island.bounds)
		footprints.append(footprint)
		bounds = footprint if not bounds.has_area() else bounds.merge(footprint)
		var first = footprint.position * WorldTypes.CHUNK_SIZE - center
		var last = footprint.end * WorldTypes.CHUNK_SIZE - center
		points.append(Vector2(first))
		points.append(Vector2(last.x, first.y))
		points.append(Vector2(last))
		points.append(Vector2(first.x, last.y))
	var hull = Geometry2D.convex_hull(points)
	var polygons = Geometry2D.offset_polygon(hull, DomainEnvelope.COASTAL_REACH_TILES, Geometry2D.JOIN_ROUND)
	assert(polygons.size() == 1, "An archipelago must have one buffered convex hull")
	var polygon: PackedVector2Array = polygons[0]
	# The extra chunk leaves an exterior ocean border for validation and routing.
	bounds = bounds.grow(ceili(float(DomainEnvelope.COASTAL_REACH_TILES) / WorldTypes.CHUNK_SIZE) + 1)
	var size = bounds.size
	var count = size.x * size.y
	var eligible = PackedByteArray()
	eligible.resize(count)
	for y in range(size.y):
		for x in range(size.x):
			var local = (bounds.position + Vector2i(x, y)) * WorldTypes.CHUNK_SIZE + Vector2i.ONE * (WorldTypes.CHUNK_SIZE / 2) - center
			eligible[y * size.x + x] = int(Geometry2D.is_point_in_polygon(Vector2(local), polygon))
	var owners = PackedInt32Array()
	owners.resize(count)
	var queue = PackedInt32Array()
	queue.resize(count)
	var parents = PackedInt32Array()
	parents.resize(count)
	parents.fill(-1)
	var head = 0
	var tail = 0
	# Every island starts from its full immutable footprint, never from a single
	# decorative land pixel. Stable seed order resolves equal-distance ties.
	for island_index in range(footprints.size()):
		var footprint = footprints[island_index]
		for y in range(footprint.position.y, footprint.end.y):
			for x in range(footprint.position.x, footprint.end.x):
				var index = (y - bounds.position.y) * size.x + x - bounds.position.x
				assert(owners[index] == 0, "Two islands cannot reserve the same chunk")
				assert(eligible[index] != 0, "The hull must contain every island footprint")
				owners[index] = island_index + 1
				parents[index] = index
				queue[tail] = index
				tail += 1
	# Multi-source flood gives every island a connected territory. It cannot
	# create isolated water chips or holes requiring extra ocean handoffs.
	while head < tail:
		var index = queue[head]
		head += 1
		var x = index % size.x
		for neighbor in [index - size.x, index - 1, index + 1, index + size.x]:
			if neighbor < 0 or neighbor >= count or (neighbor == index - 1 and x == 0) or (neighbor == index + 1 and x == size.x - 1):
				continue
			if owners[neighbor] == 0 and eligible[neighbor] != 0:
				owners[neighbor] = owners[index]
				parents[neighbor] = index
				queue[tail] = neighbor
				tail += 1
	assert(tail == eligible.count(1), "All water inside the hull must belong to an island")
	queue.resize(tail)
	var boundary = PackedByteArray()
	boundary.resize(footprints.size() + 1)
	for index in queue:
		for neighbor in [index - size.x, index - 1, index + 1, index + size.x]:
			if owners[neighbor] == 0:
				boundary[owners[index]] = 1
				break
	return {"bounds": bounds, "owners": owners, "parents": parents, "order": queue,
		"boundary": boundary, "center": center}

static func owner_at(partition: Dictionary, coords: Vector2i) -> int:
	var bounds: Rect2i = partition.bounds
	if not bounds.has_point(coords):
		return 0
	var local = coords - bounds.position
	return partition.owners[local.y * bounds.size.x + local.x]
