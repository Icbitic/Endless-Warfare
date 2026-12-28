class_name DomainPartition
extends RefCounted

const COAST_CHUNKS = DomainEnvelope.COASTAL_REACH_TILES / WorldTypes.CHUNK_SIZE

# Nearest first, in the same squared-distance metric as partition_grid.
static var coastal_offsets: Array[Vector2i] = _coastal_offsets()

static func _coastal_offsets() -> Array[Vector2i]:
	var offsets: Array[Vector2i] = []
	for y in range(-COAST_CHUNKS, COAST_CHUNKS + 1):
		for x in range(-COAST_CHUNKS, COAST_CHUNKS + 1):
			if x*x + y*y <= COAST_CHUNKS*COAST_CHUNKS:
				offsets.append(Vector2i(x,y))
	offsets.sort_custom(func(a: Vector2i, b: Vector2i): return a.length_squared() < b.length_squared())
	return offsets

# Only finished habitable land certifies the mandatory coastal belt.
# Reservations seed ownership inside it, including neighbouring islands.
static func coastal_claims(arch: Dictionary, code: int, seed_value: int, profile: TerrainGenerationProfile) -> Dictionary:
	var island: Dictionary = arch.islands[code - 1]
	var geometry = IslandGeometry.baseline(island, seed_value, profile, arch)
	var area = WorldTypes.chunk_footprint(island.bounds).grow(COAST_CHUNKS)
	var land = PackedByteArray()
	land.resize(area.get_area())
	for chunk: Vector2i in geometry.land_chunks:
		var local = chunk - area.position
		land[local.y * area.size.x + local.x] = 1
	var distance = TerrainKernel.new().distance_grid(area.size, land, COAST_CHUNKS)
	return _coastal_offers(arch, area, distance)

static func _coastal_offers(arch: Dictionary, area: Rect2i, distance: PackedFloat32Array) -> Dictionary:
	var offers: Array[Array] = []
	for i in range(COAST_CHUNKS * COAST_CHUNKS + 1): offers.append([])
	for i in distance.size():
		if distance[i] > COAST_CHUNKS: continue
		var cell = area.position + Vector2i(i % area.size.x, i / area.size.x)
		if ArchipelagoAtlas.reservation_at(arch, cell): continue
		var best = offers.size()
		var winner = 0
		var source: Vector2i
		var tied = false
		for offset in coastal_offsets:
			var cost = offset.length_squared()
			if cost > best: break
			var owner = ArchipelagoAtlas.reservation_at(arch, cell + offset)
			if not owner: continue
			if not winner or owner < winner:
				best = cost
				winner = owner
				source = cell + offset
				tied = false
			elif owner == winner:
				tied = true
		if winner: offers[best].append([cell, source, winner, tied])

	# The full heap must accept a nearest offer if the same source reaches
	# it along a strictly increasing path of winning offers. No unknown shelf
	# cell can bid less. Equal costs favour the lower island code. Two equal
	# origins for that code agree on this cell, but leave the source unknown.
	var origins: Dictionary[Vector2i, Vector2i] = {}
	var claims: Dictionary[Vector2i, int] = {}
	var reach: Dictionary[Vector2i, int] = {}
	for cost in offers.size():
		for offer in offers[cost]:
			var cell: Vector2i = offer[0]
			var source: Vector2i = offer[1]
			var winner: int = offer[2]
			var limit = COAST_CHUNKS + 1
			for step: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
				var previous = cell + step
				if previous == source or origins.get(previous) == source:
					claims[cell] = winner
					reach[cell] = ceili(sqrt(float(cost)))
					if not offer[3]: origins[cell] = source
					break
				if claims.get(previous) == winner:
					limit = mini(limit, reach[previous] + 1)
			# Even after a tie, that island can reach this neighbour at most
			# one chunk farther from its source. If no rival can bid within
			# this distance, the source is immaterial. Never assume which won.
			if not claims.has(cell) and limit <= COAST_CHUNKS and _uncontested(arch, cell, winner, limit):
				claims[cell] = winner
				reach[cell] = limit
	return claims

static func _uncontested(arch: Dictionary, cell: Vector2i, winner: int, limit: int) -> bool:
	for offset in coastal_offsets:
		if offset.length_squared() > limit * limit: break
		var code = ArchipelagoAtlas.reservation_at(arch, cell + offset)
		if code and code != winner: return false
	return true

# One geographic rule for all islands. Shape the shared water envelope, then
# grow connected territories in order of straight-line distance to each island.
static func create(arch: Dictionary, seed_value: int, profile: TerrainGenerationProfile, cancelled: Callable = Callable()) -> Dictionary:
	if cancelled.is_valid() and cancelled.call(): return {}
	var plan = _plan(arch)
	var geography = DomainEnvelope.geography(plan.bounds, seed_value, [arch], profile, cancelled)
	if geography.is_empty() or (cancelled.is_valid() and cancelled.call()): return {}
	DomainEnvelope.build(plan, geography.coast, geography.depths)
	_assign(plan)
	return {"bounds": plan.bounds, "owners": plan.owners, "center": arch.center,
		"statistics": plan.statistics}

static func _plan(arch: Dictionary) -> Dictionary:
	var footprints: Array[Rect2i] = []
	var bounds = Rect2i()
	for island in arch.islands:
		var footprint = WorldTypes.chunk_footprint(island.bounds)
		footprints.append(footprint)
		bounds = footprint if not bounds.has_area() else bounds.merge(footprint)
	# Padding keeps circular closing away from the bitmap border. It is working
	# space only; neither these rectangular bounds nor a convex hull own water.
	var belt = ceili(float(DomainEnvelope.SHELF_REACH_TILES) / WorldTypes.CHUNK_SIZE)
	bounds = bounds.grow(belt + DomainEnvelope.INLET_RADIUS_CHUNKS + 1)
	var owners = PackedInt32Array()
	owners.resize(bounds.size.x * bounds.size.y)
	for code in range(1, footprints.size() + 1):
		for chunk in arch.islands[code - 1].chunks:
			var index: int = (chunk.y - bounds.position.y) * bounds.size.x + chunk.x - bounds.position.x
			assert(owners[index] == 0, "Two islands cannot reserve the same chunk")
			owners[index] = code
	return {"bounds": bounds, "owners": owners, "footprints": footprints, "center": arch.center}

static func owner_at(partition: Dictionary, coords: Vector2i) -> int:
	var bounds: Rect2i = partition.bounds
	if not bounds.has_point(coords):
		return 0
	var local = coords - bounds.position
	return partition.owners[local.y * bounds.size.x + local.x]

static func _assign(plan: Dictionary) -> void:
	var owners = TerrainKernel.new().partition_grid(plan.bounds.size, plan.owners, plan.footprints.size(), plan.mask)
	assert(owners.size() == plan.owners.size(), "Native territory growth failed")
	plan.owners = owners
