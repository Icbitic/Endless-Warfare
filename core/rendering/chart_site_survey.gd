extends RefCounted

# One client-side survey on a background worker. Nothing here takes ownership
# of an island, requests a chunk, or writes to the running world.
const Network = preload("res://core/generation/settlement_network.gd")
enum Kind { CAMP, RUIN, WORKSHOP, VILLAGE }
static var _cache = GenerationCache.new(512, func(_value): return 1)
var bounds: Rect2i
var closest: int
var task_id: int
var places: Array = []
var _mutex = Mutex.new()
var _cancelled = false

func cancel() -> void:
	_mutex.lock()
	_cancelled = true
	_mutex.unlock()

func cancelled() -> bool:
	_mutex.lock()
	var result = _cancelled
	_mutex.unlock()
	return result

static func _symbols(sites: Array) -> Array:
	var result = []
	for site in sites:
		var kind = Kind.RUIN
		if site.get("camp",false):
			kind = Kind.CAMP
		elif site.get("village",false):
			kind = Kind.VILLAGE
		elif site.get("outpost",false):
			kind = Kind.WORKSHOP
		result.append({"local":site.bounds.get_center(), "kind":kind, "area":site.bounds.get_area(), "name":site.blueprint})
	return result

func build(seed_value: int, profile: TerrainGenerationProfile) -> void:
	if not profile or profile.ruin_density <= 0 or profile.max_ruins == 0: return
	var content = ContentCatalog.built_in()
	var key = str([seed_value,profile.snapshot(),content.rules_hash()])
	for plan in WorldRegionPlanner.query(bounds,seed_value,profile):
		if cancelled(): return
		var region = WorldRegions.materialize(plan,seed_value,profile)
		for recipe in region.islands:
			if cancelled(): return
			if not bounds.intersects(recipe.bounds): continue
			if not Network.worth_surveying(recipe.seed,profile,closest == Kind.CAMP,closest <= Kind.RUIN): continue
			# Store only the local centres, never a WorldData or the page's
			# unwrapped longitude. One cache entry serves both sides of the seam.
			var marks = _cache.get_or_build(key+":"+recipe.id,func():
				return _symbols(IslandTerrainGenerator.survey_sites(recipe,seed_value,profile,content,region)))
			for mark in marks:
				var cell: Vector2i = recipe.bounds.position + mark.local
				if bounds.has_point(cell) and mark.kind >= closest:
					places.append({"cell":cell,"kind":mark.kind,"area":mark.area,"name":mark.name})
	# Larger settlements keep their place when marks get too close together.
	places.sort_custom(func(a,b):
		if a.kind != b.kind: return a.kind > b.kind
		if a.area != b.area: return a.area > b.area
		return a.cell < b.cell)
