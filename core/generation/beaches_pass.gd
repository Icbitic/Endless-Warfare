class_name BeachesPass
extends RefCounted

const REACH = 6

func generate(world: WorldData, context: TerrainGenerationContext, heights: PackedFloat32Array) -> Dictionary:
	var counts = {"sand_cells": 0, "replaced_mud_cells": 0}
	if context.profile.beach_density == 0.0 or not world.content.flag(WorldTypes.Tile.SAND, "supports_objects"):
		return counts
	assert(heights.size() == context.land.size(), "Beaches require the finished depth field")
	# One continuous width field defines coast-attached strands. Overlapping
	# discs join nearby stretches and round their ends without altering land.
	# There are no nearest-source partitions or a second repair/trim pass.
	var ocean = context.ocean_water()
	var habitat = context.habitat()
	var stretches = context.noise(27, 96.0, 2)
	var width = context.noise(28, 32.0)
	var threshold = 0.02 - (context.profile.beach_density - 1.0) * 0.18
	var seeds = PackedInt32Array()
	var widths = PackedFloat32Array()
	for cell in context.shores:
		if habitat.coast_distance[cell] != 0:
			continue
		var pos = Vector2i(cell % context.size, cell / context.size)
		var suitability = smoothstep(threshold - 0.08, threshold + 0.12, stretches.get_noise_2dv(pos))
		suitability *= _shelf_suitability(pos, context.size, ocean, heights)
		var breadth = clampf(3.5 + width.get_noise_2dv(pos) * 4.0 + _shelter(pos, context.size, ocean) * 1.5, 2.0, REACH)
		var radius = (breadth - 0.5) * suitability
		if radius >= 1.5:
			seeds.append(cell)
			widths.append(radius)
	var beach = TerrainKernel.new().shore_band(Vector2i.ONE * context.size, context.land, seeds, widths)
	assert(beach.size() == context.land.size(), "Native beach band failed")
	for cell in range(beach.size()):
		if beach[cell] == 0 or habitat.coast_distance[cell] >= REACH:
			continue
		var pos = Vector2i(cell % context.size, cell / context.size)
		# Freshwater keeps its own soil banks, even where a lake nears the sea.
		if context.reserved(pos, 4) or _near_pool(pos, context, ocean):
			continue
		counts.replaced_mud_cells += int(world.get_cell(pos.x, pos.y, WorldTypes.Layer.TERRAIN) == WorldTypes.Tile.MUD)
		world.set_cell(pos.x, pos.y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.SAND)
		counts.sand_cells += 1
	return counts

func _shelf_suitability(pos: Vector2i, size: int, ocean: PackedByteArray, heights: PackedFloat32Array) -> float:
	# Survey the shared seabed along the outward coast normal. The same field
	# supplies water optics and surf, so a beach cannot contradict its shelf.
	var normal = Vector2.ZERO
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var point = pos + Vector2i(dx, dy)
			if point.x >= 0 and point.y >= 0 and point.x < size and point.y < size and ocean[point.y * size + point.x] != 0:
				normal += Vector2(dx, dy)
	if normal == Vector2.ZERO:
		return 0.0
	normal = normal.normalized()
	var first_depth = -1.0
	var first_distance = 0.0
	var slope = 0.0
	for step in range(1, 13):
		var offset = Vector2i((normal * step).round())
		var point = pos + offset
		if point.x < 0 or point.y < 0 or point.x >= size or point.y >= size or ocean[point.y * size + point.x] == 0:
			break # Never see through land into another bay or a freshwater basin.
		var depth = maxf(0.0, -heights[point.y * size + point.x])
		var distance = Vector2(offset).length()
		if first_depth < 0.0:
			first_depth = depth
			first_distance = distance
		elif distance > first_distance:
			slope = maxf(slope, (depth - first_depth) / (distance - first_distance))
	if first_depth < 0.0:
		return 0.0
	return (1.0 - smoothstep(1.6, 2.8, slope)) * (1.0 - smoothstep(2.0, 6.0, first_depth))

func _shelter(pos: Vector2i, size: int, ocean: PackedByteArray) -> float:
	# Water surrounded by land indicates a small inlet. Broaden those sheltered
	# beaches while keeping exposed headlands narrow.
	var water = 0
	var samples = 0
	for y in range(maxi(0, pos.y - 2), mini(size, pos.y + 3)):
		for x in range(maxi(0, pos.x - 2), mini(size, pos.x + 3)):
			water += ocean[y * size + x]
			samples += 1
	return clampf((0.4 - float(water) / samples) * 4.0, 0.0, 1.0)

func _near_pool(pos: Vector2i, context: TerrainGenerationContext, ocean: PackedByteArray) -> bool:
	for y in range(maxi(0, pos.y - 2), mini(context.size, pos.y + 3)):
		for x in range(maxi(0, pos.x - 2), mini(context.size, pos.x + 3)):
			var cell = y * context.size + x
			if context.land[cell] == 0 and ocean[cell] == 0:
				return true
	return false
