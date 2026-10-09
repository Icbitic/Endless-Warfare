class_name SoilPass
extends RefCounted

# Moisture selects connected banks and damp pockets. Exposed ocean shores are
# not wetland seeds, and small islands do not inherit a fixed-width mud ring.
const MIN_PATCH_CELLS = 8

func generate(world: WorldData, context: TerrainGenerationContext) -> Dictionary:
	var counts = {"mud_cells": 0, "marsh_islands": 0}
	if context.profile.mud_density == 0.0:
		return counts
	if not world.content.flag(WorldTypes.Tile.MUD, "walkable") or not world.content.flag(WorldTypes.Tile.MUD, "supports_objects"):
		return counts
	var habitat = context.habitat()
	counts.marsh_islands = habitat.marsh_islands.count(1)
	var limit = 0.44 - (context.profile.mud_density - 1.0) * 0.12
	var limits = PackedFloat64Array()
	limits.resize(context.islands.size())
	for island in context.islands:
		var marsh = habitat.marsh_islands[island.id] != 0
		# Most tiny islands shed moisture quickly. Rare marsh islands keep their
		# own wetter character; density settings still adjust both climates.
		var drainage = 0.10 * (1.0 - smoothstep(700.0, 5000.0, float(island.cells)))
		limits[island.id] = limit - 0.11 if marsh else limit + drainage
	var candidates = PackedByteArray()
	candidates.resize(context.land.size())
	for cell in range(context.land.size()):
		if context.land[cell] == 0:
			continue
		var pos = Vector2i(cell % context.size, cell / context.size)
		var island = context.island_ids[cell] if not context.island_ids.is_empty() else -1
		var local_limit = limits[island] if island >= 0 else limit
		if not context.reserved(pos, 4) and habitat.moisture[cell] > local_limit:
			candidates[cell] = 1
	var offsets = PackedInt32Array([-1, 1, -context.size, context.size])
	for first in range(candidates.size()):
		if candidates[first] == 0:
			continue
		var patch = PackedInt32Array([first])
		candidates[first] = 0
		var head = 0
		while head < patch.size():
			var cell = patch[head]
			head += 1
			for offset in offsets:
				var next = cell + offset
				# The final land mask has an outside water ring.
				if candidates[next] != 0:
					candidates[next] = 0
					patch.append(next)
		if patch.size() < MIN_PATCH_CELLS:
			continue
		for cell in patch:
			world.set_cell(cell % context.size, cell / context.size, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.MUD)
		counts.mud_cells += patch.size()
	return counts
