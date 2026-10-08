class_name SoilPass
extends RefCounted

# Bounded water influence and continuous noise produce banks and wet patches,
# rather than scattering individual brown cells or making uniform coast bands.
const WATER_REACH = 10

func generate(world: WorldData, context: TerrainGenerationContext) -> Dictionary:
	var counts = {"mud_cells": 0}
	if context.profile.mud_density == 0.0:
		return counts
	if not world.content.flag(WorldTypes.Tile.MUD, "walkable") or not world.content.flag(WorldTypes.Tile.MUD, "supports_objects"):
		return counts
	if context.profile.vegetation_ecology == 1:
		var habitat = context.habitat()
		var limit = 0.22 - (context.profile.mud_density - 1.0) * 0.16
		for cell in habitat.wet_cells:
			var pos = Vector2i(cell % context.size, cell / context.size)
			if not context.reserved(pos, 4) and habitat.moisture[cell] > limit:
				world.set_cell(pos.x, pos.y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.MUD)
				counts.mud_cells += 1
		return counts
	# Historical profiles retain their exact original soil/plant baselines.
	var distance = PackedByteArray()
	distance.resize(context.land.size())
	distance.fill(255)
	var queue = PackedInt32Array()
	for y in range(1, context.size - 1):
		for x in range(1, context.size - 1):
			var cell = y * context.size + x
			if context.land[cell] == 0:
				continue
			if context.land[cell - 1] == 0 or context.land[cell + 1] == 0 or context.land[cell - context.size] == 0 or context.land[cell + context.size] == 0:
				distance[cell] = 0
				queue.append(cell)
	var head = 0
	var offsets = PackedInt32Array([-1, 1, -context.size, context.size])
	while head < queue.size():
		var cell = queue[head]
		head += 1
		if distance[cell] >= WATER_REACH:
			continue
		for offset in offsets:
			var next = cell + offset
			# The guaranteed ocean ring makes all land neighbors in-bounds.
			if context.land[next] != 0 and distance[next] == 255:
				distance[next] = distance[cell] + 1
				queue.append(next)
	var patches = context.noise(24, 28.0, 3)
	var detail = context.noise(25, 7.0)
	var threshold = 0.22 - (context.profile.mud_density - 1.0) * 0.16
	for cell in queue:
		var x = cell % context.size
		var y = cell / context.size
		if context.reserved(Vector2i(x, y), 4):
			continue
		var bank = 1.0 - float(distance[cell]) / WATER_REACH
		var wetness = patches.get_noise_2d(x, y) + detail.get_noise_2d(x, y) * 0.08 + bank * 0.35
		if wetness > threshold:
			world.set_cell(x, y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.MUD)
			counts.mud_cells += 1
	return counts
