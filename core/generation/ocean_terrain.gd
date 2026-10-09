class_name OceanTerrain
extends RefCounted

# A storage-region coordinator. Atlas, elevation, feature generation, caching
# and cell assembly each have a single owner below this boundary.
static func clear_cache() -> void:
	OceanFeatureCache.clear_cache()

static func generate_island(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentCatalog, arch: Dictionary = {}) -> Dictionary:
	var key = "%d/%d/%s/%s/%s" % [TerrainGenerationProfile.VERSION, seed_value, recipe.id, JSON.stringify(settings.snapshot()), content.fingerprint()]
	var result = OceanFeatureCache.find(key)
	if result.is_empty():
		result = IslandTerrainGenerator.generate(recipe, seed_value, settings, content, arch)
		if result.error == OK:
			OceanFeatureCache.store(key, result)
	return result

static func generate_region(coords: Vector2i, seed_value: int, profile: TerrainGenerationProfile, content: ContentCatalog) -> Dictionary:
	var bounds = ProceduralTerrain.region_rect(coords, 0)
	var arches = OceanAtlas.query(bounds.grow(OceanElevation.GRID), seed_value, profile.ocean_density, profile.ocean_island_scale)
	var depths = TerrainKernel.new().seabed_grid(bounds.position, bounds.size, seed_value, arches)
	var result = {"error": OK, "chunks": {}, "geography": {"landforms": []}}
	# Bathymetry is disposable baseline data, just like terrain. Pure water
	# chunks carry elevation too, so the ocean stays varied far from any shore.
	for cy in range(ProceduralTerrain.REGION_SIZE / WorldTypes.CHUNK_SIZE):
		for cx in range(ProceduralTerrain.REGION_SIZE / WorldTypes.CHUNK_SIZE):
			var chunk_coords = coords * (ProceduralTerrain.REGION_SIZE / WorldTypes.CHUNK_SIZE) + Vector2i(cx, cy)
			var chunk = WorldChunkData.new()
			chunk.elevation.resize(WorldTypes.CHUNK_SIZE * WorldTypes.CHUNK_SIZE)
			for y in range(WorldTypes.CHUNK_SIZE):
				for x in range(WorldTypes.CHUNK_SIZE):
					chunk.elevation[y * WorldTypes.CHUNK_SIZE + x] = depths[(cy * 32 + y) * bounds.size.x + cx * 32 + x]
			result.chunks[chunk_coords] = chunk
	for arch in arches:
		var features = TerrainKernel.new().feature_grid(bounds.position, bounds.size, [arch])
		assert(features.size() == depths.size(), "Native terrain identity sampling failed")
		for recipe in arch.landforms:
			if not recipe.bounds.intersects(bounds):
				continue
			var feature = generate_island(recipe, seed_value, profile, content, arch)
			if feature.error != OK:
				return {"error": feature.error}
			TerrainRegionAssembler.copy_island(result.chunks, feature, recipe, bounds, features)
			var record = recipe.duplicate(true)
			record.cells = feature.report.land_cells
			result.geography.landforms.append(record)
	return result
