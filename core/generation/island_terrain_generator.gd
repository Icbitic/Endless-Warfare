class_name IslandTerrainGenerator
extends RefCounted

# Complete land features own their coast, inland pools and decoration context.
# They know nothing about region residency, worker scheduling or the LRU.
static func generate(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentRegistry, arch: Dictionary = {}) -> Dictionary:
	if arch.is_empty():
		arch = OceanAtlas.archipelago(recipe.address, seed_value, settings.ocean_density, settings.ocean_island_scale)
	var elevation = OceanElevation.new(seed_value, [arch], settings.ocean_coast_complexity)
	var source = WorldData.new(recipe.bounds.size.x, recipe.seed, content)
	var profile = settings.copy()
	profile.river_probability = 0.0
	# Islets are mostly wilderness. Larger islands occasionally carry abandoned
	# homesteads; their existing ruin/farm passes keep paths tied to those sites.
	var rng = OceanAtlas.random_for(recipe.seed, Vector2i.ZERO, "settlement-v1")
	if recipe.radius < 70 or rng.randf() < 0.45:
		profile.ruin_density = 0.0
		profile.farm_density = 0.0
	var context = TerrainGenerationContext.new(source, profile)
	if not recipe.habitable:
		context.clearing_radius = 0
	var heights = PackedFloat32Array()
	heights.resize(context.land.size())
	for y in range(context.size):
		for x in range(context.size):
			var cell = y * context.size + x
			heights[cell] = elevation.height(recipe.bounds.position + Vector2i(x, y), recipe)
			context.land[cell] = int(heights[cell] > 0.0)
	context.island_sites.append({"center": context.center, "bounds": Rect2i(0, 0, context.size, context.size), "cells": context.land.count(1)})
	LandscapePass.new().complete(context)
	# Every named uplift identifies one connected landmass. Suppress accidental
	# one-pixel fragments before assigning a stable island identity.
	var main = context.island_at(context.center)
	for cell in range(context.land.size()):
		if context.land[cell] != 0 and context.island_ids[cell] != main:
			context.land[cell] = 0
		if context.land[cell] == 0:
			heights[cell] = minf(heights[cell], -0.5)
		else:
			heights[cell] = maxf(heights[cell], 0.5)
	context.find_islands()
	IslandCoastDepth.apply(heights, context, recipe.radius)
	var report = TerrainDecorationPipeline.new().generate(source, context)
	return {"error": OK, "world": source, "heights": heights, "report": report}
