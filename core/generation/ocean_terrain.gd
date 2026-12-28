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

static func island_baseline(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentCatalog, arch: Dictionary = {}) -> Dictionary:
	var key = _cache_key(recipe, seed_value, settings, content)
	return _cache.get_or_build(key, func():
		var result = IslandTerrainGenerator.generate(recipe, seed_value, settings, content, arch)
		assert(result.error == OK, "Island decoration failed")
		var chunks = {}
		for coords in result.world.chunks:
			var chunk: WorldChunkData = result.world.chunks[coords]
			chunks[coords] = {"terrain": chunk.terrain, "water_bodies": chunk.water_bodies, "settlement": chunk.settlement, "objects": chunk.objects, "revision": chunk.revision, "landform_height":chunk.landform_height}
		var baseline = {"heights": result.heights, "report": result.report, "chunks": chunks,
			"generation_info": result.world.generation_info}
		GenerationCache.freeze(baseline)
		return baseline)

static func cached_island(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentCatalog) -> Dictionary:
	var cached: Variant = _cache.find(_cache_key(recipe, seed_value, settings, content))
	return cached if cached != null else {}

static func _cache_key(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentCatalog) -> String:
	return "%d/%d/%s/%s/%s/%s" % [TerrainGenerationProfile.VERSION, seed_value, recipe.id, JSON.stringify(settings.snapshot()), content.rules_hash(),str(recipe.get("habitat_origin",recipe.bounds.position))]

static func generate_island(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentCatalog, arch: Dictionary = {}) -> Dictionary:
	# Authoring tools need a mutable complete island. Streaming reads the frozen
	# baseline directly and copies only the requested footprint.
	var data = island_baseline(recipe, seed_value, settings, content, arch)
	var source = WorldData.new(recipe.bounds.size.x, recipe.seed, content)
	source.island_survey = data.heights.duplicate()
	source.island_shelf = TerrainKernel.new().island_shelf(source.island_survey)
	source.climate_seed = seed_value
	source.climate_offset = recipe.get("habitat_origin",recipe.bounds.position)
	source.generation_info = data.generation_info.duplicate(true)
	for coords in data.chunks:
		var chunk = WorldChunkData.new()
		chunk.terrain = data.chunks[coords].terrain.duplicate()
		chunk.water_bodies = data.chunks[coords].water_bodies.duplicate()
		chunk.settlement = data.chunks[coords].settlement.duplicate()
		chunk.landform_height = data.chunks[coords].landform_height.duplicate()
		chunk.objects.assign(data.chunks[coords].objects)
		chunk.revision = data.chunks[coords].revision
		source.chunks[coords] = chunk
	return {"error": OK, "world": source, "heights": data.heights.duplicate(), "report": data.report.duplicate(true)}

static func generate_region(coords: Vector2i, seed_value: int, profile: TerrainGenerationProfile, content: ContentCatalog) -> Dictionary:
	return generate_area(ProceduralTerrain.region_rect(coords), seed_value, profile, content)

static func generate_chunk(coords: Vector2i, seed_value: int, profile: TerrainGenerationProfile, content: ContentCatalog) -> WorldChunkData:
	var result = generate_area(Rect2i(coords * WorldTypes.CHUNK_SIZE, Vector2i.ONE * WorldTypes.CHUNK_SIZE), seed_value, profile, content)
	return result.chunks[coords]

static func generate_area(bounds: Rect2i, seed_value: int, profile: TerrainGenerationProfile, content: ContentCatalog) -> Dictionary:
	var regions = WorldRegions.query(bounds.grow(WorldEnvironmentSampler.SAMPLE_MARGIN), seed_value, profile)
	var environment = WorldEnvironmentSampler.sample(bounds.position, bounds.size, seed_value, profile, regions)
	var result = {"error": OK, "chunks": TerrainRegionAssembler.from_heights(bounds, environment.heights), "geography": {"landforms": []}}
	for entry in environment.landforms:
		var recipe: Dictionary = entry.recipe
		# An island's underwater apron can reach a chunk without any dry land
		# or freshwater in it. The sampler already composed that seabed.
		if entry.identities.has(recipe.code):
			var feature = island_baseline(recipe, seed_value, profile, content, entry.region)
			TerrainRegionAssembler.copy_island(result.chunks, feature, recipe, bounds, entry.identities)
		var record = recipe.duplicate(true)
		record.cells = entry.land_cells
		result.geography.landforms.append(record)
	return result
