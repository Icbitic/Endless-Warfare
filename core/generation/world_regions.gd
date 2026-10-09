class_name WorldRegions
extends RefCounted

# Built-in providers share one planning grid and one bounded field cache.
# Adding a provider does not change storage, transport or actor ownership.
const PROVIDERS = {
	WorldRegionPlan.Kind.ARCHIPELAGO: preload("res://core/generation/archipelago_generator.gd"),
}
static var _cache = GenerationCache.new(16, func(_value): return 1)

static func query(area: Rect2i, seed_value: int, settings: TerrainGenerationProfile = null, kind: int = -1) -> Array:
	var profile = settings if settings else TerrainGenerationProfile.new()
	var result = []
	for plan in WorldRegionPlanner.query(area, seed_value, profile, kind):
		result.append(materialize(plan, seed_value, profile))
	return result

static func materialize(plan: WorldRegionPlan, seed_value: int, profile: TerrainGenerationProfile) -> Dictionary:
	return _cache.get_or_build(_key(plan, seed_value, profile), func():
		var result: Dictionary = PROVIDERS[plan.kind].generate(plan, seed_value, profile)
		GenerationCache.freeze(result)
		return result)

static func cached(plan: WorldRegionPlan, seed_value: int, profile: TerrainGenerationProfile) -> Dictionary:
	var result: Variant = _cache.find(_key(plan, seed_value, profile))
	return result if result != null else {}

static func clear_cache() -> void:
	_cache.clear()

static func stats() -> Dictionary:
	return _cache.stats()

static func _key(plan: WorldRegionPlan, seed_value: int, profile: TerrainGenerationProfile) -> String:
	return JSON.stringify([TerrainGenerationProfile.VERSION, seed_value, plan.id, plan.kind, plan.seed_value, plan.center, profile.ocean_island_scale])
