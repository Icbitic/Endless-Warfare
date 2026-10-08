class_name VegetationPass
extends RefCounted

func generate(world: WorldData, context: TerrainGenerationContext) -> Dictionary:
	var counts = {"trees": 0, "dead_trees": 0, "bushes": 0}
	if not world.content.flag(WorldTypes.Tile.LAND, "supports_objects"):
		return counts
	if context.profile.tree_density == 0.0 and context.profile.bush_density == 0.0:
		return counts
	var forest = context.noise(41, context.profile.forest_scale, 3)
	var moisture = context.noise(42, context.profile.forest_scale * 1.7)
	var seed_value = context.stage_seed(43)
	var habitat = context.habitat() if context.profile.vegetation_ecology == 1 else null
	var candidate_limit = context.profile.tree_density + context.profile.bush_density * 1.85
	if habitat != null:
		candidate_limit = context.profile.tree_density * 1.12 + context.profile.bush_density * 1.85 * 1.25
	# Avoid six world/dictionary lookups per candidate. Previous passes have
	# finished their overlays, so this worker-owned occupancy buffer is stable.
	var occupied = PackedByteArray()
	occupied.resize(context.land.size())
	for coords in world.chunks:
		for local in world.chunks[coords].objects:
			var pos = coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
			occupied[pos.y * context.size + pos.x] = 1
	for y in range(1, context.size - 1):
		for x in range(1, context.size - 1):
			var pos = Vector2i(x, y)
			var cell = y * context.size + x
			if context.land[cell] == 0 or occupied[cell] != 0 or context.reserved(pos) or (not context.cultivated.is_empty() and context.cultivated[cell] != 0):
				continue
			var roll = _random_cell(cell, seed_value)
			if roll >= candidate_limit:
				continue
			var ground = world.get_cell(x, y, WorldTypes.Layer.TERRAIN)
			if ground == WorldTypes.Tile.WET_SAND or not world.content.flag(ground, "supports_objects"):
				continue
			var woodland = clampf((forest.get_noise_2d(x, y) + 0.15) * 1.7, 0.0, 1.0)
			var wetness = moisture.get_noise_2d(x, y)
			var shore = not context.is_land(x - 2, y) or not context.is_land(x + 2, y) or not context.is_land(x, y - 2) or not context.is_land(x, y + 2)
			var trees = context.profile.tree_density * woodland * woodland
			if shore and habitat == null:
				trees *= 0.15
			var bushes = context.profile.bush_density * (0.35 + woodland + (0.5 if shore else 0.0))
			if habitat != null:
				var weights = habitat.vegetation_weights(cell, ground)
				trees *= weights.x
				bushes *= weights.y
				wetness = habitat.moisture[cell]
			if ground == WorldTypes.Tile.SAND:
				trees *= 0.03
				bushes *= 0.05
			var tile = -1
			if roll < trees:
				var dead_probability = context.profile.dead_tree_ratio + maxf(0.0, -wetness - 0.1) * 0.65
				tile = WorldTypes.Tile.DEAD_TREE if _random_cell(cell, seed_value + 1) < dead_probability else WorldTypes.Tile.TREE
				counts["dead_trees" if tile == WorldTypes.Tile.DEAD_TREE else "trees"] += 1
			elif roll < trees + bushes:
				tile = WorldTypes.Tile.BUSH
				counts.bushes += 1
			if tile >= 0:
				world.set_cell(x, y, WorldTypes.Layer.PLANT, tile)
	return counts

func _random_cell(cell: int, seed_value: int) -> float:
	# A bounded integer mix keeps vegetation stable around occupied ruin cells.
	var value = (cell ^ seed_value) & 0xffffffff
	value = (((value >> 16) ^ value) * 0x45d9f3b) & 0xffffffff
	value = (((value >> 16) ^ value) * 0x45d9f3b) & 0xffffffff
	value = (value >> 16) ^ value
	return (value & 0xffffff) / 16777216.0
