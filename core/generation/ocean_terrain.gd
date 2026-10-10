class_name OceanTerrain
extends RefCounted

# Storage-region assembly is separate from world regions and actor ownership.
# Cached decoration contains data only; each reader gets its own mutable world.
const CAPACITY_CELLS = 1500000
static var _cache = GenerationCache.new(CAPACITY_CELLS, func(value): return value.heights.size())

static func clear_cache() -> void:
	_cache.clear()

static func stats() -> Dictionary:
	return _cache.stats()

static func generate_island(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentCatalog, arch: Dictionary = {}) -> Dictionary:
	var key = "%d/%d/%s/%s/%s" % [TerrainGenerationProfile.VERSION, seed_value, recipe.id, JSON.stringify(settings.snapshot()), content.fingerprint()]
	var data: Dictionary = _cache.get_or_build(key, func():
		var result = IslandTerrainGenerator.generate(recipe, seed_value, settings, content, arch)
		assert(result.error == OK, "Island decoration failed")
		var chunks = {}
		for coords in result.world.chunks:
			var chunk: WorldChunkData = result.world.chunks[coords]
			chunks[coords] = {"terrain": chunk.terrain, "water_bodies": chunk.water_bodies, "objects": chunk.objects, "revision": chunk.revision}
		var baseline = {"heights": result.heights, "report": result.report, "chunks": chunks,
			"generation_info": result.world.generation_info}
		GenerationCache.freeze(baseline)
		return baseline)
	var source = WorldData.new(recipe.bounds.size.x, recipe.seed, content)
	source.generation_info = data.generation_info.duplicate(true)
	for coords in data.chunks:
		var chunk = WorldChunkData.new()
		chunk.terrain = data.chunks[coords].terrain.duplicate()
		chunk.water_bodies = data.chunks[coords].water_bodies.duplicate()
		chunk.objects.assign(data.chunks[coords].objects)
		chunk.revision = data.chunks[coords].revision
		source.chunks[coords] = chunk
	return {"error": OK, "world": source, "heights": data.heights.duplicate(), "report": data.report.duplicate(true)}

static func generate_region(coords: Vector2i, seed_value: int, profile: TerrainGenerationProfile, content: ContentCatalog) -> Dictionary:
	var bounds = ProceduralTerrain.region_rect(coords)
	var regions = WorldRegions.query(bounds.grow(WorldEnvironmentSampler.SAMPLE_MARGIN), seed_value, profile)
	var environment = WorldEnvironmentSampler.sample(bounds.position, bounds.size, seed_value, profile, regions)
	var result = {"error": OK, "chunks": TerrainRegionAssembler.from_heights(bounds, environment.heights), "geography": {"landforms": []}}
	for entry in environment.landforms:
		var recipe: Dictionary = entry.recipe
		var feature = generate_island(recipe, seed_value, profile, content, entry.region)
		if feature.error != OK:
			return {"error": feature.error}
		TerrainRegionAssembler.copy_island(result.chunks, feature, recipe, bounds, entry.identities)
		var record = recipe.duplicate(true)
		record.cells = feature.report.land_cells
		result.geography.landforms.append(record)
	return result
