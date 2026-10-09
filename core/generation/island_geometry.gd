class_name IslandGeometry
extends RefCounted

# The shared geographic baseline for terrain, domain allocation and charts.
# No terrain cells, decoration or scene objects are materialized here.
static func generate(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, arch: Dictionary) -> Dictionary:
	var profile = settings.copy()
	profile.river_probability = 0.0
	var context = TerrainGenerationContext.new(recipe.bounds.size.x, recipe.seed, profile)
	context.center = recipe.center - recipe.bounds.position
	if not recipe.habitable:
		context.clearing_radius = 0
	var heights = TerrainKernel.new().island_grid(recipe, seed_value, [arch], profile.ocean_coast_complexity)
	assert(heights.size() == context.land.size(), "Native island geometry sampling failed")
	for cell in range(heights.size()):
		context.land[cell] = int(heights[cell] > 0.0)
	context.island_sites.append({"center": context.center, "bounds": Rect2i(0, 0, context.size, context.size), "cells": context.land.count(1)})
	LandscapePass.new().complete(context)
	# Refinement cannot put land into another island's reserved chunk. The
	# reservation follows sea-level components, while sample rectangles overlap.
	var changed = false
	for cell in range(context.land.size()):
		if context.land[cell] == 0:
			continue
		var point: Vector2i = recipe.bounds.position + Vector2i(cell % context.size, cell / context.size)
		if OceanAtlas.reservation_at(arch, WorldData.chunk_at(point)) != recipe.code:
			context.land[cell] = 0
			changed = true
	if changed:
		context.find_islands()
	# One named island is one connected landmass, including its protected core.
	var main = context.island_at(context.center)
	for cell in range(context.land.size()):
		if context.land[cell] != 0 and context.island_ids[cell] != main:
			context.land[cell] = 0
		heights[cell] = minf(heights[cell], -0.5) if context.land[cell] == 0 else maxf(heights[cell], 0.5)
	context.find_islands()
	heights = TerrainKernel.new().coast_depth_grid(Vector2i.ONE * context.size, heights, context.land, context.ocean_water(), recipe.radius)
	assert(heights.size() == context.land.size(), "Native coastal depth failed")
	return {"context": context, "heights": heights}
