class_name DomainEnvelope
extends RefCounted

# A coastal target, rather than a hard cap on sheltered waters between islands.
const COASTAL_REACH_TILES = 192
const INLET_RADIUS_CHUNKS = 6

static func coast_mask(arch: Dictionary, plan: Dictionary, seed_value: int, complexity: float) -> BitMap:
	var coast = BitMap.new()
	coast.create(plan.bounds.size)
	var kernel = TerrainKernel.new()
	# Interior domains are protected wholesale; only exposed islands need their
	# native land silhouette sampled. No decoration or streamed terrain is built.
	for code in range(1, plan.boundary.size()):
		if plan.boundary[code] == 0:
			continue
		var recipe: Dictionary = arch.islands[code - 1]
		var heights = kernel.island_grid(recipe, seed_value, [arch], complexity)
		var bounds: Rect2i = recipe.bounds
		assert(heights.size() == bounds.size.x * bounds.size.y, "Native coast sampling failed")
		var found_land = false
		for y in range(bounds.size.y):
			for x in range(bounds.size.x):
				if heights[y * bounds.size.x + x] > 0.0:
					coast.set_bitv(WorldData.chunk_at(bounds.position + Vector2i(x, y)) - plan.bounds.position, true)
					found_land = true
		# Landscape finishing guarantees a core for even the smallest named islet.
		if not found_land:
			coast.set_bitv(WorldData.chunk_at(recipe.center) - plan.bounds.position, true)
	return coast

static func trim(plan: Dictionary, coast: BitMap) -> void:
	var size: Vector2i = plan.bounds.size
	var area = Rect2i(Vector2i.ZERO, size)
	var owners: PackedInt32Array = plan.owners
	var parents: PackedInt32Array = plan.parents
	var order: PackedInt32Array = plan.order
	var keep = PackedByteArray()
	keep.resize(owners.size())
	coast.grow_mask(ceili(float(COASTAL_REACH_TILES) / WorldTypes.CHUNK_SIZE), area)
	var interior = 0
	for index in order:
		var protected = plan.boundary[owners[index]] == 0
		if protected:
			interior += 1
		keep[index] = int(protected or parents[index] == index or coast.get_bit(index % size.x, index / size.x))
	# These operations only restore retained water, so convergence is finite.
	# Closing removes narrow exterior incursions; filling removes enclosed holes;
	# parent closure preserves each island's original route to its own footprint.
	var passes = 0
	while true:
		var before = keep.count(1)
		_close_inlets(keep, owners, size)
		_fill_holes(keep, owners, size)
		for offset in range(order.size() - 1, -1, -1):
			var index = order[offset]
			if keep[index] != 0:
				keep[parents[index]] = 1
		passes += 1
		if keep.count(1) == before:
			break
	for index in order:
		if keep[index] == 0:
			owners[index] = 0
	plan.owners = owners
	plan.statistics = {"planned_chunks": order.size(), "retained_chunks": keep.count(1),
		"trimmed_chunks": order.size() - keep.count(1), "protected_interior_chunks": interior,
		"boundary_islands": plan.boundary.count(1), "closure_passes": passes}

static func _close_inlets(keep: PackedByteArray, owners: PackedInt32Array, size: Vector2i) -> void:
	var mask = BitMap.new()
	mask.create(size)
	for index in range(keep.size()):
		if keep[index] != 0:
			mask.set_bit(index % size.x, index / size.x, true)
	var area = Rect2i(Vector2i.ZERO, size)
	# Native circular morphology avoids adding another axis-aligned flood shape.
	mask.grow_mask(INLET_RADIUS_CHUNKS, area)
	mask.grow_mask(-INLET_RADIUS_CHUNKS, area)
	for index in range(keep.size()):
		if owners[index] != 0 and mask.get_bit(index % size.x, index / size.x):
			keep[index] = 1

static func _fill_holes(keep: PackedByteArray, owners: PackedInt32Array, size: Vector2i) -> void:
	var exterior = PackedByteArray()
	exterior.resize(keep.size())
	var queue = PackedInt32Array()
	queue.resize(keep.size())
	var head = 0
	var tail = 0
	# A complete perimeter seed handles concave envelopes and disconnected lobes.
	for index in range(keep.size()):
		var x = index % size.x
		var y = index / size.x
		if (x == 0 or x == size.x - 1 or y == 0 or y == size.y - 1) and keep[index] == 0:
			exterior[index] = 1
			queue[tail] = index
			tail += 1
	while head < tail:
		var index = queue[head]
		head += 1
		var x = index % size.x
		for neighbor in [index - size.x, index - 1, index + 1, index + size.x]:
			if neighbor < 0 or neighbor >= keep.size() or (neighbor == index - 1 and x == 0) or (neighbor == index + 1 and x == size.x - 1):
				continue
			if keep[neighbor] == 0 and exterior[neighbor] == 0:
				exterior[neighbor] = 1
				queue[tail] = neighbor
				tail += 1
	for index in range(keep.size()):
		if owners[index] != 0 and exterior[index] == 0:
			keep[index] = 1
