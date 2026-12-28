class_name IslandTerrainGenerator
extends RefCounted

# Complete land features own their coast, inland pools and decoration context.
# They know nothing about region residency, worker scheduling or the LRU.
static func generate(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentCatalog, arch: Dictionary = {}) -> Dictionary:
	var prepared = _prepare(recipe,seed_value,settings,content,arch)
	var source: WorldData = prepared.world
	var context: TerrainGenerationContext = prepared.context
	var heights: PackedFloat32Array = prepared.heights
	var report = TerrainDecorationPipeline.new().generate(source, context, heights)
	# Preserve authored land elevation for surface relief without changing the
	# existing water/coast elevation channel or any logical terrain cell.
	var kernel = TerrainKernel.new()
	for coords: Vector2i in source.chunks:
		source.chunks[coords].landform_height = kernel.island_relief(context.size,coords,heights)
	return {"error": OK, "world": source, "heights": heights, "report": report}

# The chart needs the positions actually selected by RuinsPass. Stop there,
# before laying roads, planting forests, building roofs or allocating relief.
static func survey_sites(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentCatalog, arch: Dictionary) -> Array:
	if not recipe.habitable or settings.ruin_density <= 0 or settings.max_ruins == 0: return []
	var cached = OceanTerrain.cached_island(recipe,seed_value,settings,content)
	if not cached.is_empty(): return cached.report.ruins
	var prepared = _prepare(recipe,seed_value,settings,content,arch)
	var pipeline = TerrainDecorationPipeline.new(TerrainDecorationPipeline.through_sites())
	return pipeline.generate(prepared.world,prepared.context,prepared.heights).ruins

static func _prepare(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentCatalog, arch: Dictionary) -> Dictionary:
	if arch.is_empty():
		arch = ArchipelagoAtlas.archipelago(recipe.address, seed_value, settings)
	var source = WorldData.new(recipe.bounds.size.x, recipe.seed, content)
	source.climate_seed = seed_value
	source.climate_offset = recipe.get("habitat_origin",recipe.bounds.position)
	var profile = settings.copy()
	var climate = WorldClimate.normals(Vector2(source.climate_offset)+Vector2.ONE*source.map_size*0.5,seed_value)
	WorldClimate.planting_profile(profile,climate)
	if not recipe.habitable:
		profile.ruin_density = 0.0
	var geometry = IslandGeometry.generate(recipe, seed_value, profile, arch)
	var context: TerrainGenerationContext = geometry.context
	context.climate = climate
	var heights: PackedFloat32Array = geometry.heights
	return {"world":source,"context":context,"heights":heights}
