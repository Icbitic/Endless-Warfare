class_name OceanTerrain
extends RefCounted

const ELEVATION = preload("res://core/generation/ocean_elevation.gd")
# Adjacent storage regions often intersect the same large island. Share its
# immutable baseline between workers, with an LRU bounded by generated cells.
# Region assembly always copies cells; gameplay never mutates these features.
const CACHE_CELLS = 1500000
static var _features: Dictionary = {}
static var _recent: Array[String] = []
static var _cached_cells: int = 0
static var _mutex = Mutex.new()

static func clear_cache() -> void:
	_mutex.lock()
	_features.clear()
	_recent.clear()
	_cached_cells = 0
	_mutex.unlock()

static func generate_island(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentRegistry, arch: Dictionary = {}) -> Dictionary:
	var key = "%d/%s/%s/%s" % [seed_value, recipe.id, JSON.stringify(settings.snapshot()), content.fingerprint()]
	_mutex.lock()
	if _features.has(key):
		_recent.erase(key)
		_recent.append(key)
		var feature: Dictionary = _features[key]
		_mutex.unlock()
		return feature
	_mutex.unlock()
	var result = _generate_island(recipe, seed_value, settings, content, arch)
	if result.error != OK:
		return result
	var cells: int = result.heights.size()
	_mutex.lock()
	if not _features.has(key) and cells <= CACHE_CELLS:
		while _cached_cells + cells > CACHE_CELLS and not _recent.is_empty():
			var oldest = _recent.pop_front()
			_cached_cells -= _features[oldest].heights.size()
			_features.erase(oldest)
		_features[key] = result
		_recent.append(key)
		_cached_cells += cells
	_mutex.unlock()
	return result

static func _generate_island(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentRegistry, arch: Dictionary) -> Dictionary:
	if arch.is_empty():
		arch = OceanAtlas.archipelago(recipe.address, seed_value, settings.ocean_density, settings.ocean_island_scale, settings.ocean_cluster_layout)
	var elevation = ELEVATION.new(seed_value, [arch], settings.ocean_coast_complexity)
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
	var generator = TerrainGenerator.new()
	var error = generator._decorate(source, context, {})
	return {"error": error, "world": source, "heights": heights, "report": generator.report}

static func generate_region(coords: Vector2i, seed_value: int, profile: TerrainGenerationProfile, content: ContentRegistry) -> Dictionary:
	var bounds = ProceduralTerrain.region_rect(coords, 0)
	var arches = OceanAtlas.query(bounds.grow(OceanElevation.GRID), seed_value, profile.ocean_density, profile.ocean_island_scale, profile.ocean_cluster_layout)
	var elevation = ELEVATION.new(seed_value, arches, profile.ocean_coast_complexity)
	var result = {"error": OK, "chunks": {}, "geography": {"islands": []}}
	# Bathymetry is disposable baseline data, just like terrain. Pure water
	# chunks carry elevation too, so the ocean stays varied far from any shore.
	for cy in range(ProceduralTerrain.REGION_SIZE / WorldTypes.CHUNK_SIZE):
		for cx in range(ProceduralTerrain.REGION_SIZE / WorldTypes.CHUNK_SIZE):
			var chunk_coords = coords * (ProceduralTerrain.REGION_SIZE / WorldTypes.CHUNK_SIZE) + Vector2i(cx, cy)
			var chunk = WorldChunkData.new()
			chunk.elevation.resize(WorldTypes.CHUNK_SIZE * WorldTypes.CHUNK_SIZE)
			for y in range(WorldTypes.CHUNK_SIZE):
				for x in range(WorldTypes.CHUNK_SIZE):
					chunk.elevation[y * WorldTypes.CHUNK_SIZE + x] = elevation.seabed(chunk_coords * WorldTypes.CHUNK_SIZE + Vector2i(x, y))
			result.chunks[chunk_coords] = chunk
	for arch in arches:
		for recipe in arch.islands:
			if not recipe.bounds.intersects(bounds):
				continue
			var feature = generate_island(recipe, seed_value, profile, content, arch)
			if feature.error != OK:
				return {"error": feature.error}
			var source: WorldData = feature.world
			var overlap: Rect2i = recipe.bounds.intersection(bounds)
			for y in range(overlap.position.y, overlap.end.y):
				for x in range(overlap.position.x, overlap.end.x):
					var point = Vector2i(x, y)
					var local = point - recipe.bounds.position
					var chunk_coords = WorldData.chunk_at(point)
					var chunk: WorldChunkData = result.chunks[chunk_coords]
					var in_chunk = point - chunk_coords * WorldTypes.CHUNK_SIZE
					var index = in_chunk.y * WorldTypes.CHUNK_SIZE + in_chunk.x
					chunk.elevation[index] = feature.heights[local.y * source.map_size + local.x]
					chunk.terrain[index] = source.get_cell(local.x, local.y, 0)
			for source_coords in source.chunks:
				for local in source.chunks[source_coords].objects:
					var point = recipe.bounds.position + source_coords * WorldTypes.CHUNK_SIZE + Vector2i(local.x, local.y)
					if bounds.has_point(point):
						ProceduralTerrain._write(result.chunks, point, local.z, source.chunks[source_coords].objects[local])
			var record = recipe.duplicate(true)
			record.cells = feature.report.land_cells
			result.geography.islands.append(record)
	return result
