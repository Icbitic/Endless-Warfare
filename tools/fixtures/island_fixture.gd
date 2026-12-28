class_name IslandFixture
extends RefCounted

# Development-only selection of a complete production island. No alternate
# landscape rules or artificial finite-world layout lives in this fixture.
static func create(seed_value: int, settings: TerrainGenerationProfile = null, with_ruins: bool = false) -> Dictionary:
	return _create(seed_value,settings,with_ruins,45.0,0.0,false)

static func create_biome(seed_value: int, latitude: float, longitude: float = 0.0, settings: TerrainGenerationProfile = null, with_ruins: bool = true) -> Dictionary:
	return _create(seed_value,settings,with_ruins,latitude,longitude,true)

# Repeat fixed camera comparisons on the same coast, whether the island
# this seed produces today is a wilderness, camp or trading town.
static func survey(latitude: float = 45.0, longitude: float = 0.0, geographic: bool = false) -> Dictionary:
	return _create(99, null, false, latitude, longitude, geographic, 2)

# A fixed production site for camera comparisons and roof checks.
static func woodland_ruin() -> Dictionary:
	return at_index(1, 10, 45.0, false)

static func at_index(seed_value: int, index: int, latitude: float, geographic: bool = true) -> Dictionary:
	return _create(seed_value, null, false, latitude, 0.0, geographic, index)

static func _create(seed_value: int, settings: TerrainGenerationProfile, with_ruins: bool, latitude: float, longitude: float, geographic: bool, index: int = -1) -> Dictionary:
	var profile = settings if settings else TerrainGenerationProfile.new()
	var arch = ArchipelagoAtlas.archipelago(Vector2i.ZERO, seed_value, profile)
	var content = ContentCatalog.built_in()
	var recipes = [arch.islands[index]] if index >= 0 else arch.islands
	for recipe in recipes:
		# Reuse the production coastline, habitat passes and settlement recipe at
		# a review latitude. No alternate biome generator lives in the preview.
		var located = recipe.duplicate(true)
		located.habitat_origin = WorldGeography.cell_at(longitude,latitude)-Vector2i.ONE*(recipe.bounds.size.x/2)
		var feature = OceanTerrain.generate_island(located, seed_value, profile, content, arch)
		if not with_ruins or not feature.report.ruins.is_empty():
			feature.world.climate_enabled = geographic
			feature.recipe = located
			return feature
	assert(false, "Fixture seed has no island with ruins")
	return {"error": ERR_DOES_NOT_EXIST}
