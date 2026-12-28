class_name IslandGeometry
extends RefCounted

# Immutable finished geography is shared by terrain, domains and charts.
# Decoration receives a fresh context; it never mutates the cached baseline.
const CAPACITY_CELLS = 4000000
static var _cache = GenerationCache.new(CAPACITY_CELLS, func(value): return value.heights.size())

static func baseline(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, arch: Dictionary) -> Dictionary:
	var key = JSON.stringify([TerrainGenerationProfile.VERSION, seed_value, recipe.id, recipe.seed, arch.seed,
		recipe.bounds, recipe.radius, recipe.habitable, settings.ocean_island_scale, settings.ocean_coast_complexity, settings.pond_density, settings.starting_clearance])
	return _cache.get_or_build(key, func(): return _build(recipe, seed_value, settings, arch))

static func generate(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, arch: Dictionary) -> Dictionary:
	var data = baseline(recipe, seed_value, settings, arch)
	var profile = settings.copy()
	var context = TerrainGenerationContext.new(recipe.bounds.size.x, recipe.seed, profile)
	context.center = recipe.center - recipe.bounds.position
	context.clearing_radius = data.clearing_radius
	context.land = data.land.duplicate()
	context.mainland = data.mainland.duplicate()
	context.mainland_cells = data.mainland_cells
	context.land_cells = data.land_cells
	context.island_ids = data.island_ids.duplicate()
	context.shores = data.shores.duplicate()
	context.islands.assign(data.islands.duplicate(true))
	context.pond_count = data.pond_count
	return {"context": context, "heights": data.heights.duplicate()}

static func clear_cache() -> void:
	_cache.clear()

static func stats() -> Dictionary:
	return _cache.stats()

static func _build(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, arch: Dictionary) -> Dictionary:
	var profile = settings.copy()
	var context = TerrainGenerationContext.new(recipe.bounds.size.x, recipe.seed, profile)
	context.center = recipe.center - recipe.bounds.position
	if not recipe.habitable:
		context.clearing_radius = 0
	var kernel = TerrainKernel.new()
	var heights = kernel.island_grid(recipe, seed_value, [arch], profile.ocean_coast_complexity)
	assert(heights.size() == context.land.size(), "Native island geometry sampling failed")
	context.land = kernel.land_mask(heights)
	context.land_cells = context.land.count(1)
	LandscapePass.new().complete(context, heights)
	var main = context.island_at(context.center)
	var finished = kernel.finish_land(heights, context.land, context.island_ids, main)
	context.land = finished.land
	heights = finished.heights
	context.find_islands()
	heights = kernel.coast_profile_grid(Vector2i.ONE * context.size, heights, context.land, context.ocean_water(), recipe.radius)
	assert(heights.size() == context.land.size(), "Native coastal profile failed")
	var data = {"heights": heights, "land": context.land, "ocean": context.ocean_water(), "mainland": context.mainland,
		"mainland_cells": context.mainland_cells, "land_cells": context.land_cells, "island_ids": context.island_ids,
		"shores": context.shores, "islands": context.islands,
		"clearing_radius": context.clearing_radius, "pond_count": context.pond_count,
		"land_chunks": kernel.land_chunks(recipe.bounds.position, recipe.bounds.size, heights)}
	GenerationCache.freeze(data)
	return data
