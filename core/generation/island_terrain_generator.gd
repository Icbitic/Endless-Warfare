class_name IslandTerrainGenerator
extends RefCounted

# Complete land features own their coast, inland pools and decoration context.
# They know nothing about region residency, worker scheduling or the LRU.
static func generate(recipe: Dictionary, seed_value: int, settings: TerrainGenerationProfile, content: ContentCatalog, arch: Dictionary = {}) -> Dictionary:
	if arch.is_empty():
		arch = OceanAtlas.archipelago(recipe.address, seed_value, settings.ocean_density, settings.ocean_island_scale)
	var source = WorldData.new(recipe.bounds.size.x, recipe.seed, content)
	var profile = settings.copy()
	profile.river_probability = 0.0
	# Islets are mostly wilderness. Larger islands occasionally carry abandoned
	# homesteads; their existing ruin/farm passes keep paths tied to those sites.
	var rng = OceanAtlas.random_for(recipe.seed, Vector2i.ZERO, "settlement-v1")
	if not recipe.habitable or rng.randf() < 0.45:
		profile.ruin_density = 0.0
		profile.farm_density = 0.0
	var geometry = IslandGeometry.generate(recipe, seed_value, profile, arch)
	var context: TerrainGenerationContext = geometry.context
	var heights: PackedFloat32Array = geometry.heights
	var report = TerrainDecorationPipeline.new().generate(source, context)
	return {"error": OK, "world": source, "heights": heights, "report": report}
