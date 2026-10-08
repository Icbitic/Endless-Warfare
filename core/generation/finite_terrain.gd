class_name FiniteTerrain
extends RefCounted

# Bounded maps use the same feature assembly and decoration pipeline as
# open oceans, with a finite geographic layout for tools and small scenarios.
static func generate_region(coords: Vector2i, size: int, seed_value: int, profile: TerrainGenerationProfile, content: ContentRegistry) -> Dictionary:
	var bounds = ProceduralTerrain.region_rect(coords, size)
	if not bounds.has_area():
		return {"error": ERR_INVALID_PARAMETER}
	var plan = OceanLayoutPlan.create(size, seed_value, profile)
	var result = {"error": OK, "chunks": {}, "geography": {"island_groups": []}, "start": plan.start}
	for recipe in plan.island_groups:
		if not recipe.bounds.intersects(bounds):
			continue
		var source = WorldData.new(recipe.bounds.size.x, recipe.seed, content)
		var generator = TerrainGenerator.new()
		var error = generator.generate_island_group(source, recipe, profile)
		if error != OK:
			return {"error": error}
		TerrainRegionAssembler.copy_feature(result.chunks, source, recipe.bounds.position, bounds)
		result.geography.island_groups.append(recipe.duplicate(true))
	return result
