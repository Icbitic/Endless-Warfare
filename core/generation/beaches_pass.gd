class_name BeachesPass
extends RefCounted

const REACH = 6

func generate(world: WorldData, context: TerrainGenerationContext) -> Dictionary:
	var counts = {"sand_cells": 0, "wet_sand_cells": 0, "replaced_mud_cells": 0}
	if context.profile.beach_density == 0.0:
		return counts
	for tile in [WorldTypes.Tile.SAND, WorldTypes.Tile.WET_SAND]:
		if not world.content.flag(tile, "walkable") or not world.content.flag(tile, "supports_objects"):
			return counts
	# Only water connected to the outside ocean seeds beaches. Pools retain
	# their original soil and a two-cell unsanded buffer, even near the coast.
	var ocean = context.ocean_water()
	var distance = PackedByteArray()
	distance.resize(context.land.size())
	distance.fill(255)
	var breadths = PackedByteArray()
	breadths.resize(context.land.size())
	var stretches = context.noise(27, 48.0, 3)
	var width = context.noise(28, 20.0)
	var edge = context.noise(29, 9.0)
	var threshold = 0.02 - (context.profile.beach_density - 1.0) * 0.18
	var queue = PackedInt32Array()
	for cell in context.shores:
		var pos = Vector2i(cell % context.size, cell / context.size)
		for step in TerrainGenerationContext.NEIGHBORS:
			var next = pos + step
			if ocean[next.y * context.size + next.x] != 0:
				distance[cell] = 0
				if stretches.get_noise_2dv(pos) >= threshold:
					var breadth = clampf(3.5 + width.get_noise_2dv(pos) * 5.0 + _shelter(pos, context.size, ocean) * 1.5, 2.0, REACH)
					breadths[cell] = roundi(breadth * 4.0)
				queue.append(cell)
				break
	var head = 0
	while head < queue.size():
		var cell = queue[head]
		head += 1
		if distance[cell] >= REACH - 1:
			continue
		for step in TerrainGenerationContext.NEIGHBORS:
			var pos = Vector2i(cell % context.size, cell / context.size) + step
			var next = pos.y * context.size + pos.x
			if context.is_land(pos.x, pos.y) and distance[next] == 255:
				distance[next] = distance[cell] + 1
				breadths[next] = breadths[cell]
				queue.append(next)
	# Plan the whole strand before writing tiles. This permits a bounded closing
	# to remove narrow grass fingers without changing the island's land mask.
	var beach = PackedByteArray()
	beach.resize(context.land.size())
	for cell in queue:
		var pos = Vector2i(cell % context.size, cell / context.size)
		if context.reserved(pos, 4) or breadths[cell] == 0:
			continue
		if distance[cell] >= breadths[cell] * 0.25 or _near_pool(pos, context, ocean):
			continue
		beach[cell] = 1
	beach = _close_strands(beach, ocean, queue, context)
	for cell in queue:
		if beach[cell] == 0:
			continue
		var pos = Vector2i(cell % context.size, cell / context.size)
		var wet = distance[cell] == 0 or (distance[cell] == 1 and edge.get_noise_2dv(pos) > 0.08)
		counts.replaced_mud_cells += int(world.get_cell(pos.x, pos.y, WorldTypes.Layer.TERRAIN) == WorldTypes.Tile.MUD)
		world.set_cell(pos.x, pos.y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.WET_SAND if wet else WorldTypes.Tile.SAND)
		counts["wet_sand_cells" if wet else "sand_cells"] += 1
	return counts

func _close_strands(beach: PackedByteArray, ocean: PackedByteArray, candidates: PackedInt32Array, context: TerrainGenerationContext) -> PackedByteArray:
	# Radius-one morphological closing of sand + ocean fills small land slits
	# between a beach and water. Broad grassy headlands survive. Only land next
	# to planned sand can change, so this cannot create new unrelated beaches.
	# Cache dilation samples lazily around the coastal frontier, rather than
	# scanning the entire island twice or depending on mutation order.
	var result = beach.duplicate()
	var dilated = PackedByteArray()
	dilated.resize(beach.size())
	dilated.fill(255)
	var size = context.size
	var offsets = PackedInt32Array([-size - 1, -size, -size + 1, -1, 0, 1, size - 1, size, size + 1])
	for cell in candidates:
		if beach[cell] != 0:
			continue
		var pos = Vector2i(cell % size, cell / size)
		if pos.x < 2 or pos.y < 2 or pos.x >= size - 2 or pos.y >= size - 2:
			continue
		var adjacent = false
		for offset in offsets:
			adjacent = adjacent or beach[cell + offset] != 0
		if not adjacent:
			continue
		var closed = true
		for offset in offsets:
			var sample = cell + offset
			if dilated[sample] == 255:
				dilated[sample] = 0
				for step in offsets:
					if beach[sample + step] != 0 or ocean[sample + step] != 0:
						dilated[sample] = 1
						break
			if dilated[sample] == 0:
				closed = false
				break
		if closed and not context.reserved(pos, 4) and not _near_pool(pos, context, ocean):
			result[cell] = 1
	return result

func _shelter(pos: Vector2i, size: int, ocean: PackedByteArray) -> float:
	# Water surrounded by land indicates a small inlet. Broaden those sheltered
	# beaches while keeping exposed headlands narrow. Inherit this coastal width
	# inland so a patch cannot appear as an unrelated sand island in the grass.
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
