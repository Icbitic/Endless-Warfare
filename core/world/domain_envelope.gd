class_name DomainEnvelope
extends RefCounted

# A guaranteed shore belt, a bounded shelf influence and rounded local joins.
# Enclosed waters remain island-owned regardless of their depth.
const COASTAL_REACH_TILES = 192
const SHELF_REACH_TILES = 768
const SHELF_DEPTH = 300.0
const INLET_RADIUS_CHUNKS = COASTAL_REACH_TILES * 2 / WorldTypes.CHUNK_SIZE
const DEPTH_SMOOTHING_CHUNKS = 2

static func geography(bounds: Rect2i, seed_value: int, arches: Array, profile: TerrainGenerationProfile) -> Dictionary:
	# Sample the regional seabed and overlay the SAME finished island heights
	# used by streamed terrain, including submerged slopes and pool bottoms.
	var radius = DEPTH_SMOOTHING_CHUNKS
	var padded = bounds.grow(radius)
	var raw = TerrainKernel.new().seabed_grid(padded.position * WorldTypes.CHUNK_SIZE + Vector2i.ONE * (WorldTypes.CHUNK_SIZE / 2), padded.size, seed_value, arches, WorldTypes.CHUNK_SIZE)
	assert(raw.size() == padded.size.x * padded.size.y, "Native bathymetry sampling failed")
	var coast = BitMap.new()
	coast.create(bounds.size)
	for arch in arches:
		var features = TerrainKernel.new().feature_grid(padded.position * WorldTypes.CHUNK_SIZE + Vector2i.ONE * (WorldTypes.CHUNK_SIZE / 2), padded.size, [arch], WorldTypes.CHUNK_SIZE)
		for recipe in arch.landforms:
			var area: Rect2i = recipe.bounds
			var chunks = OceanAtlas._chunk_footprint(area).intersection(padded)
			if not chunks.has_area():
				continue
			var geometry = IslandGeometry.generate(recipe, seed_value, profile, arch)
			var heights: PackedFloat32Array = geometry.heights
			for y in range(chunks.position.y, chunks.end.y):
				for x in range(chunks.position.x, chunks.end.x):
					var point = Vector2i(x, y) * WorldTypes.CHUNK_SIZE + Vector2i.ONE * (WorldTypes.CHUNK_SIZE / 2)
					if area.has_point(point):
						var local = point - area.position
						var index = (y - padded.position.y) * padded.size.x + x - padded.position.x
						var owner = features[index]
						var height: float = heights[local.y * area.size.x + local.x]
						if owner == recipe.code or height > 0.0:
							raw[index] = height
						elif owner == 0:
							raw[index] = maxf(raw[index], height)
			# Islets affect physical seabed depth but never seed a territory or
			# enlarge its coast belt. They inherit the domain covering their chunk.
			if not recipe.habitable:
				continue
			for y in range(area.size.y):
				for x in range(area.size.x):
					if heights[y * area.size.x + x] > 0.0:
						var chunk = WorldData.chunk_at(area.position + Vector2i(x, y))
						if bounds.has_point(chunk):
							coast.set_bitv(chunk - bounds.position, true)
	# A padded 5x5 average removes local noise without request-boundary seams.
	# Land contributes zero water depth rather than a negative depth.
	var stride = padded.size.x + 1
	var sums = PackedFloat64Array()
	sums.resize(stride * (padded.size.y + 1))
	for y in range(padded.size.y):
		var row = 0.0
		for x in range(padded.size.x):
			row += maxf(0.0, -raw[y * padded.size.x + x])
			sums[(y + 1) * stride + x + 1] = sums[y * stride + x + 1] + row
	var result = PackedFloat32Array()
	result.resize(bounds.size.x * bounds.size.y)
	var width = radius * 2 + 1
	for y in range(bounds.size.y):
		for x in range(bounds.size.x):
			var total = sums[(y + width) * stride + x + width] - sums[y * stride + x + width] - sums[(y + width) * stride + x] + sums[y * stride + x]
			result[y * bounds.size.x + x] = total / (width * width)
	return {"coast": coast, "depths": result}

static func build(plan: Dictionary, coast: BitMap, depths: PackedFloat32Array) -> void:
	var size: Vector2i = plan.bounds.size
	var owners: PackedInt32Array = plan.owners
	assert(depths.size() == owners.size(), "Every planning chunk needs smoothed bathymetry")
	var sources = PackedByteArray()
	sources.resize(owners.size())
	for index in range(sources.size()):
		sources[index] = int(coast.get_bit(index % size.x, index / size.x))
	var distances = TerrainKernel.new().distance_grid(size, sources, SHELF_REACH_TILES / WorldTypes.CHUNK_SIZE)
	assert(distances.size() == owners.size(), "Native shore distance sampling failed")
	var keep = PackedByteArray()
	keep.resize(owners.size())
	var shelf_mask = PackedByteArray()
	shelf_mask.resize(owners.size())
	for index in range(owners.size()):
		var distance = distances[index] * WorldTypes.CHUNK_SIZE
		var coastal = owners[index] != 0 or distance <= COASTAL_REACH_TILES
		# A single continuous score combines depth and distance. Shallow shelves
		# extend local waters; deep basins and distant ridges remain far ocean.
		var shelf = pow(distance / SHELF_REACH_TILES, 2) + pow(depths[index] / SHELF_DEPTH, 2) <= 1.0
		keep[index] = int(coastal or shelf)
		shelf_mask[index] = int(shelf and not coastal)
	var passes = 0
	while true:
		var before = keep.count(1)
		_close_inlets(keep, size)
		_fill_holes(keep, size)
		passes += 1
		if keep.count(1) == before:
			break
	# A shallow shoal detached from every island is still far ocean. Retain only
	# cardinally connected components containing a reserved island footprint.
	var seeds = PackedInt32Array()
	for index in range(owners.size()):
		if owners[index] != 0:
			seeds.append(index)
	keep = _reachable(keep, size, seeds, 1)
	var shelf_chunks = 0
	for index in range(keep.size()):
		if keep[index] != 0 and shelf_mask[index] != 0:
			shelf_chunks += 1
	plan.mask = keep
	plan.statistics = {"reserved_chunks": owners.size() - owners.count(0),
		"shelf_chunks": shelf_chunks, "retained_chunks": keep.count(1),
		"coastal_groups": _components(keep, size).size(), "closure_passes": passes}

static func _close_inlets(keep: PackedByteArray, size: Vector2i) -> void:
	# Close each connected coastal/shelf group on its own. Global closing would
	# manufacture a deep-water bridge from an outlying island to the main shelf.
	for component in _components(keep, size):
		var bounds: Rect2i = component.bounds.grow(INLET_RADIUS_CHUNKS + 1)
		var mask = BitMap.new()
		mask.create(bounds.size)
		for index in component.cells:
			mask.set_bitv(Vector2i(index % size.x, index / size.x) - bounds.position, true)
		var area = Rect2i(Vector2i.ZERO, bounds.size)
		mask.grow_mask(INLET_RADIUS_CHUNKS, area)
		mask.grow_mask(-INLET_RADIUS_CHUNKS, area)
		for y in range(component.bounds.position.y, component.bounds.end.y):
			for x in range(component.bounds.position.x, component.bounds.end.x):
				if mask.get_bitv(Vector2i(x, y) - bounds.position):
					keep[y * size.x + x] = 1

static func _components(mask: PackedByteArray, size: Vector2i) -> Array:
	var visited = PackedByteArray()
	visited.resize(mask.size())
	var components = []
	for start in range(mask.size()):
		if mask[start] == 0 or visited[start] != 0:
			continue
		var cells = PackedInt32Array([start])
		var bounds = Rect2i(Vector2i(start % size.x, start / size.x), Vector2i.ONE)
		visited[start] = 1
		var head = 0
		while head < cells.size():
			var index = cells[head]
			head += 1
			var x = index % size.x
			bounds = bounds.expand(Vector2i(x, index / size.x))
			for next in [index - size.x, index - 1, index + 1, index + size.x]:
				if next < 0 or next >= mask.size() or (next == index - 1 and x == 0) or (next == index + 1 and x == size.x - 1):
					continue
				if mask[next] != 0 and visited[next] == 0:
					visited[next] = 1
					cells.append(next)
		components.append({"cells": cells, "bounds": bounds})
	return components

static func _fill_holes(keep: PackedByteArray, size: Vector2i) -> void:
	var seeds = PackedInt32Array()
	for index in range(keep.size()):
		var x = index % size.x
		var y = index / size.x
		if (x == 0 or x == size.x - 1 or y == 0 or y == size.y - 1) and keep[index] == 0:
			seeds.append(index)
	var exterior = _reachable(keep, size, seeds, 0)
	for index in range(keep.size()):
		if exterior[index] == 0:
			keep[index] = 1

static func _reachable(mask: PackedByteArray, size: Vector2i, seeds: PackedInt32Array, value: int) -> PackedByteArray:
	var visited = PackedByteArray()
	visited.resize(mask.size())
	var queue = PackedInt32Array()
	queue.resize(mask.size())
	var head = 0
	var tail = 0
	for index in seeds:
		visited[index] = 1
		queue[tail] = index
		tail += 1
	while head < tail:
		var index = queue[head]
		head += 1
		var x = index % size.x
		for neighbor in [index - size.x, index - 1, index + 1, index + size.x]:
			if neighbor < 0 or neighbor >= mask.size() or (neighbor == index - 1 and x == 0) or (neighbor == index + 1 and x == size.x - 1):
				continue
			if mask[neighbor] == value and visited[neighbor] == 0:
				visited[neighbor] = 1
				queue[tail] = neighbor
				tail += 1
	return visited
