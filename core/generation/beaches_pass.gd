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
	var gentle_coast = PackedByteArray()
	gentle_coast.resize(context.land.size())
	for cell in context.shores:
		if habitat.coast_distance[cell] != 0:
			continue
		var pos = Vector2i(cell % context.size, cell / context.size)
		var normal = ShoreProfile.outward(context.land, context.size, cell)
		var survey = ShoreProfile.survey(context.land, heights, PackedByteArray(), context.size, cell, normal, 1.0)
		gentle_coast[cell] = int(ShoreProfile.edge(survey) == ShoreProfile.Edge.GENTLE)
		var suitability = smoothstep(threshold - 0.08, threshold + 0.12, stretches.get_noise_2dv(pos))
		var shelter = TerrainHabitat._shelter(pos, context, ocean)
		suitability *= ShoreProfile.beach_suitability(survey) * lerpf(0.8, 1.0, shelter)
		var breadth = clampf(3.5 + width.get_noise_2dv(pos) * 4.0 + shelter * 1.5, 2.0, REACH)
		var radius = (breadth - 0.5) * suitability
		if radius >= 1.5:
			seeds.append(cell)
			widths.append(radius)
	var beach = TerrainKernel.new().shore_band(Vector2i.ONE * context.size, context.land, seeds, widths)
	assert(beach.size() == context.land.size(), "Native beach band failed")
	for cell in range(beach.size()):
		if beach[cell] == 0 or habitat.coast_distance[cell] >= REACH:
			continue
		# A disc from a neighbouring beach cannot flatten a raised headland.
		if habitat.coast_distance[cell] == 0 and gentle_coast[cell] == 0:
			continue
		var pos = Vector2i(cell % context.size, cell / context.size)
		# Freshwater keeps its own soil banks, even where a lake nears the sea.
		if context.reserved(pos, 4) or _near_pool(pos, context, ocean):
			continue
		counts.replaced_mud_cells += int(world.get_cell(pos.x, pos.y, WorldTypes.Layer.TERRAIN) == WorldTypes.Tile.MUD)
		world.set_cell(pos.x, pos.y, WorldTypes.Layer.TERRAIN, WorldTypes.Tile.SAND)
		counts.sand_cells += 1
	return counts

func _near_pool(pos: Vector2i, context: TerrainGenerationContext, ocean: PackedByteArray) -> bool:
	for y in range(maxi(0, pos.y - 2), mini(context.size, pos.y + 3)):
		for x in range(maxi(0, pos.x - 2), mini(context.size, pos.x + 3)):
			var cell = y * context.size + x
			if context.land[cell] == 0 and ocean[cell] == 0:
				return true
	return false
