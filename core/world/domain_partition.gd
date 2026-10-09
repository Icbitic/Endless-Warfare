class_name DomainPartition
extends RefCounted

# One geographic rule for all islands. Shape the shared water envelope, then
# grow connected territories in order of straight-line distance to each island.
static func create(arch: Dictionary, seed_value: int, profile: TerrainGenerationProfile) -> Dictionary:
	var plan = _plan(arch)
	var geography = DomainEnvelope.geography(plan.bounds, seed_value, [arch], profile)
	DomainEnvelope.build(plan, geography.coast, geography.depths)
	_assign(plan)
	return {"bounds": plan.bounds, "owners": plan.owners, "center": arch.center,
		"statistics": plan.statistics}

static func _plan(arch: Dictionary) -> Dictionary:
	var footprints: Array[Rect2i] = []
	var bounds = Rect2i()
	for island in arch.islands:
		var footprint = OceanAtlas._chunk_footprint(island.bounds)
		footprints.append(footprint)
		bounds = footprint if not bounds.has_area() else bounds.merge(footprint)
	# Padding keeps circular closing away from the bitmap border. It is working
	# space only; neither these rectangular bounds nor a convex hull own water.
	var belt = ceili(float(DomainEnvelope.SHELF_REACH_TILES) / WorldTypes.CHUNK_SIZE)
	bounds = bounds.grow(belt + DomainEnvelope.INLET_RADIUS_CHUNKS + 1)
	var owners = PackedInt32Array()
	owners.resize(bounds.size.x * bounds.size.y)
	for code in range(1, footprints.size() + 1):
		var footprint = footprints[code - 1]
		for y in range(footprint.position.y, footprint.end.y):
			for x in range(footprint.position.x, footprint.end.x):
				var index = (y - bounds.position.y) * bounds.size.x + x - bounds.position.x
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
	var footprints: Array[Rect2i] = []
	for footprint in plan.footprints:
		footprints.append(Rect2i(footprint.position - plan.bounds.position, footprint.size))
	var owners = TerrainKernel.new().partition_grid(plan.bounds.size, plan.owners, footprints, plan.mask)
	assert(owners.size() == plan.owners.size(), "Native territory growth failed")
	plan.owners = owners
