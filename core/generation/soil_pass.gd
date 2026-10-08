class_name SoilPass
extends RefCounted

# Bounded water influence and continuous noise produce banks and wet patches,
# rather than scattering individual brown cells or making uniform coast bands.
func generate(world: WorldData, context: TerrainGenerationContext) -> Dictionary:
	var counts = {"mud_cells": 0}
	if context.profile.mud_density == 0.0:
		return counts
	if not world.content.flag(WorldTypes.Tile.MUD, "walkable") or not world.content.flag(WorldTypes.Tile.MUD, "supports_objects"):
		return counts
	var habitat = context.habitat()
	var limit = 0.22 - (context.profile.mud_density - 1.0) * 0.16
	for cell in habitat.wet_cells:
		var pos = Vector2i(cell % context.size, cell / context.size)
		if not context.reserved(pos, 4) and habitat.moisture[cell] > limit:
			world.set_cell(pos.x, pos.y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.MUD)
			counts.mud_cells += 1
	return counts
