class_name SoilPass
extends GenerationStage

# Moisture selects connected banks and damp pockets. Exposed ocean shores are
# not wetland seeds, and small islands do not inherit a fixed-width mud ring.
const MIN_PATCH_CELLS = 8

func _init() -> void:
	super(&"soil", [])

func generate(run: TerrainGenerationRun) -> Dictionary:
	var world = run.world
	var context = run.context
	var counts = {"painted_mud_cells": 0, "marsh_islands": 0}
	if context.profile.mud_density == 0.0:
		return counts
	if not world.content.has_flag(WorldTypes.Tile.MUD, ContentCatalog.Flag.WALKABLE) or not world.content.has_flag(WorldTypes.Tile.MUD, ContentCatalog.Flag.SUPPORTS_OBJECTS):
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
	# Hand-built landscapes without labelled islands use the default limit.
	limits.append(limit)
	var cells = TerrainKernel.new().mud_patches(context.size, context.land, context.island_ids,
		habitat.moisture, limits, context.center, context.clearing_radius + 4, MIN_PATCH_CELLS)
	for cell in cells:
		world.set_cell(cell % context.size, cell / context.size, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.MUD)
	counts.painted_mud_cells = cells.size()
	return counts
