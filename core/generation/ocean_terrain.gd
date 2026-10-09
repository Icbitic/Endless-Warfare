class_name OceanTerrain
extends RefCounted

# A storage-region coordinator. Atlas, elevation, feature generation, caching
# and cell assembly each have a single owner below this boundary.
static func clear_cache() -> void:
	OceanFeatureCache.clear_cache()

static func generate_island(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentRegistry, arch: Dictionary = {}) -> Dictionary:
	var key = "%d/%d/%s/%s/%s" % [TerrainGenerationProfile.VERSION, seed_value, recipe.id, JSON.stringify(settings.snapshot()), content.fingerprint()]
	var result = OceanFeatureCache.find(key)
	if result.is_empty():
		result = IslandTerrainGenerator.generate(recipe, seed_value, settings, content, arch)
		if result.error == OK:
			OceanFeatureCache.store(key, result)
	return result

static func generate_region(coords: Vector2i, seed_value: int, profile: TerrainGenerationProfile, content: ContentRegistry) -> Dictionary:
	var bounds = ProceduralTerrain.region_rect(coords, 0)
	var arches = OceanAtlas.query(bounds.grow(OceanElevation.GRID), seed_value, profile.ocean_density, profile.ocean_island_scale)
	var elevation = OceanElevation.new(seed_value, arches, profile.ocean_coast_complexity)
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
			TerrainRegionAssembler.copy_feature(result.chunks, feature.world, recipe.bounds.position, bounds, feature.heights)
			var record = recipe.duplicate(true)
			record.cells = feature.report.land_cells
			result.geography.islands.append(record)
	return result
