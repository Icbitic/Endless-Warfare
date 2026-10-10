class_name ArchipelagoAtlas
extends RefCounted

# An island-only view of world regions, for territory and home discovery.
# Terrain/environment sampling uses WorldRegions directly.
static func query(area: Rect2i, seed_value: int, profile: TerrainGenerationProfile = null) -> Array:
	return WorldRegions.query(area, seed_value, profile, WorldRegionPlan.Kind.ARCHIPELAGO)

static func archipelago(address: Vector2i, seed_value: int, profile: TerrainGenerationProfile = null) -> Dictionary:
	var settings = profile if profile else TerrainGenerationProfile.new()
	var plan = WorldRegionPlanner.at(address, seed_value, settings)
	return WorldRegions.materialize(plan, seed_value, settings) if plan != null and plan.kind == WorldRegionPlan.Kind.ARCHIPELAGO else {}

static func recipe_for(id: String, seed_value: int, profile: TerrainGenerationProfile = null) -> Dictionary:
	var pieces = id.split("/")
	if pieces.size() != 2 or not pieces[1].is_valid_int():
		return {}
	var address = pieces[0].split(":")
	if address.size() != 2 or not address[0].is_valid_int() or not address[1].is_valid_int():
		return {}
	if absi(int(address[0])) > WorldTypes.OCEAN_COORD_LIMIT / WorldRegionPlanner.CELL_SPAN or absi(int(address[1])) > WorldTypes.OCEAN_COORD_LIMIT / WorldRegionPlanner.CELL_SPAN:
		return {}
	var arch = archipelago(Vector2i(int(address[0]), int(address[1])), seed_value, profile)
	var index = int(pieces[1])
	if arch.is_empty() or index < 0 or index >= arch.landforms.size() or arch.landforms[index].id != id:
		return {}
	return arch.landforms[index]

static func reservation_at(arch: Dictionary, chunk: Vector2i) -> int:
	var local: Vector2i = chunk - arch.chunk_origin
	var size: Vector2i = arch.chunk_size
	if local.x < 0 or local.y < 0 or local.x >= size.x or local.y >= size.y:
		return 0
	return arch.chunk_domains[local.y * size.x + local.x]

# Terrain identity follows the shared warped elevation, never domain borders.
# Batched sampling uses TerrainKernel.feature_grid; this is for sparse lookups.
static func landform_at(arch: Dictionary, point: Vector2i) -> int:
	return TerrainKernel.new().feature_grid(point, Vector2i.ONE, [arch])[0]
