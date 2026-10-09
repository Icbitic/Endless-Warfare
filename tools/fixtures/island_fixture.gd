class_name IslandFixture
extends RefCounted

# Development-only selection of a complete production island. No alternate
# landscape rules or artificial finite-world layout lives in this fixture.
static func create(seed_value: int, settings: TerrainGenerationProfile = null, with_farm: bool = false) -> Dictionary:
	var profile = settings if settings else TerrainGenerationProfile.new()
	var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, seed_value, profile)
	var content = ContentCatalog.built_in()
	for recipe in arch.islands:
		var feature = OceanTerrain.generate_island(recipe, seed_value, profile, content, arch)
		if not with_farm or not feature.report.farms.sites.is_empty():
			feature.recipe = recipe
			return feature
	assert(false, "Fixture seed has no island with the requested farm")
	return {"error": ERR_DOES_NOT_EXIST}
