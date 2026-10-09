class_name OceanAtlas
extends RefCounted

# Cells index features, not coastlines. All features have bounded influence,
# and are reconstructed by their owner address independently of loading order.
const CELL_SPAN = 24576
const ANCHOR_JITTER = 6000
const MIN_SEPARATION = 18000
const REACH = 6400
const CACHE_LIMIT = 16
const FAMILIES = ["drowned_highlands", "volcanic_arc", "skerry_labyrinth", "lagoon_province"]
const COMPOSITIONS = ["inner_sea", "twin_realms", "fading_frontier", "branching"]
static var _cache: Dictionary = {}
static var _recent: Array[String] = []
static var _mutex = Mutex.new()

static func random_for(seed_value: int, address: Vector2i, salt: String) -> RandomNumberGenerator:
	var rng = RandomNumberGenerator.new()
	rng.seed = ("%d:%d:%d:%s" % [seed_value, address.x, address.y, salt]).sha256_text().substr(0, 15).hex_to_int()
	return rng

static func address_at(cell: Vector2i) -> Vector2i:
	return Vector2i(WorldTypes.floor_div(cell.x + CELL_SPAN / 2, CELL_SPAN), WorldTypes.floor_div(cell.y + CELL_SPAN / 2, CELL_SPAN))

static func query(area: Rect2i, seed_value: int, density: float = 1.0, island_scale: float = TerrainGenerationProfile.DEFAULTS.ocean_island_scale) -> Array:
	var first = address_at(area.position - Vector2i.ONE * (REACH + ANCHOR_JITTER))
	var last = address_at(area.end + Vector2i.ONE * (REACH + ANCHOR_JITTER))
	var result = []
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var candidate = site(Vector2i(x, y), seed_value, density)
			if not candidate.is_empty() and candidate.bounds.intersects(area):
				result.append(_build_archipelago(candidate.address, seed_value, candidate.center, island_scale))
	return result

static func archipelago(address: Vector2i, seed_value: int, density: float = 1.0, island_scale: float = TerrainGenerationProfile.DEFAULTS.ocean_island_scale) -> Dictionary:
	var anchor = site(address, seed_value, density)
	return {} if anchor.is_empty() else _build_archipelago(address, seed_value, anchor.center, island_scale)

static func site(address: Vector2i, seed_value: int, density: float = 1.0) -> Dictionary:
	var anchor = _anchor(address, seed_value, density)
	if not anchor.enabled:
		return {}
	if absi(anchor.center.x) + REACH > WorldTypes.OCEAN_COORD_LIMIT or absi(anchor.center.y) + REACH > WorldTypes.OCEAN_COORD_LIMIT:
		return {}
	# Local priority thinning permits large jitter without nearby archipelagos
	# colliding. Neither selection nor spacing depends on exploration order.
	for y in range(-1, 2):
		for x in range(-1, 2):
			var neighbour = address + Vector2i(x, y)
			if neighbour == address:
				continue
			var other = _anchor(neighbour, seed_value, density)
			if other.enabled and Vector2(anchor.center - other.center).length() < MIN_SEPARATION and (other.priority < anchor.priority or other.priority == anchor.priority and neighbour < address):
				return {}
	return {"id": "%d:%d" % [address.x, address.y], "address": address, "center": anchor.center,
		"bounds": Rect2i(anchor.center - Vector2i.ONE * REACH, Vector2i.ONE * (REACH * 2))}

static func cached_archipelago(address: Vector2i, seed_value: int, island_scale: float) -> Dictionary:
	var key = JSON.stringify([seed_value, address.x, address.y, island_scale])
	_mutex.lock()
	var result: Dictionary = _cache.get(key, {})
	_mutex.unlock()
	return result.duplicate(true)

static func clear_cache() -> void:
	_mutex.lock()
	_cache.clear()
	_recent.clear()
	_mutex.unlock()

static func _anchor(address: Vector2i, seed_value: int, density: float) -> Dictionary:
	var rng = random_for(seed_value, address, "anchors-v2")
	var enabled = rng.randf() <= minf(0.85, density * 0.72) or address == Vector2i.ZERO
	return {"enabled": enabled, "center": address * CELL_SPAN + Vector2i(rng.randi_range(-ANCHOR_JITTER, ANCHOR_JITTER), rng.randi_range(-ANCHOR_JITTER, ANCHOR_JITTER)),
		"priority": -1 if address == Vector2i.ZERO else rng.randi()}

static func recipe_for(id: String, seed_value: int, density: float = 1.0, island_scale: float = TerrainGenerationProfile.DEFAULTS.ocean_island_scale) -> Dictionary:
	var pieces = id.split("/")
	if pieces.size() != 2 or not pieces[1].is_valid_int():
		return {}
	var address = pieces[0].split(":")
	if address.size() != 2 or not address[0].is_valid_int() or not address[1].is_valid_int():
		return {}
	if absi(int(address[0])) > WorldTypes.OCEAN_COORD_LIMIT / CELL_SPAN or absi(int(address[1])) > WorldTypes.OCEAN_COORD_LIMIT / CELL_SPAN:
		return {}
	var arch = archipelago(Vector2i(int(address[0]), int(address[1])), seed_value, density, island_scale)
	var index = int(pieces[1])
	if arch.is_empty() or index < 0 or index >= arch.landforms.size() or arch.landforms[index].id != id:
		return {}
	return arch.landforms[index]

static func _build_archipelago(address: Vector2i, seed_value: int, origin: Vector2i, island_scale: float) -> Dictionary:
	var key = JSON.stringify([seed_value, address.x, address.y, island_scale])
	_mutex.lock()
	var cached: Dictionary = _cache.get(key, {})
	if not cached.is_empty():
		_recent.erase(key)
		_recent.append(key)
	_mutex.unlock()
	if not cached.is_empty():
		return cached.duplicate(true)
	var rng = random_for(seed_value, address, "regional-geography-v3")
	var land_seed = rng.randi_range(0, 2147483647)
	var geography = TerrainKernel.new().archipelago_geography(origin, REACH, seed_value, land_seed, island_scale)
	assert(not geography.is_empty() and not geography.islands.is_empty(), "Regional geography must contain complete islands")
	var id = "%d:%d" % [address.x, address.y]
	var arch = {"id": id, "address": address, "center": origin, "reach": REACH, "seed": land_seed,
		"bounds": Rect2i(origin - Vector2i.ONE * REACH, Vector2i.ONE * (REACH * 2)),
		"field_origin": geography.field_origin, "field_size": geography.field_size, "elevation": geography.elevation,
		"field_features": geography.field_features,
		"chunk_origin": geography.chunk_origin, "chunk_size": geography.chunk_size, "chunk_domains": geography.chunk_domains,
		"family": FAMILIES[geography.family], "composition": COMPOSITIONS[geography.composition],
		"groups": [], "ridges": [], "landforms": [], "islands": [], "waters": geography.waters, "raw_components": geography.raw_components,
		"minimum_passage": geography.minimum_passage, "rejected_spacing": geography.rejected_spacing}
	for source in geography.groups:
		var group = {"id": "%s/g%d" % [id, arch.groups.size()], "center": source.center, "islands": []}
		arch.groups.append(group)
		arch.ridges.append(source.ridge)
	for source in geography.landforms:
		var index = arch.landforms.size()
		var group: Dictionary = arch.groups[0]
		for candidate in arch.groups:
			if Vector2i(candidate.center - source.center).length_squared() < Vector2i(group.center - source.center).length_squared():
				group = candidate
		var island = source.duplicate()
		island.merge({"id": "%s/%d" % [id, index], "archipelago": id, "address": address,
			"seed": rng.randi_range(0, 2147483647), "angle": 0.0, "group": group.id})
		arch.landforms.append(island)
		if island.habitable:
			arch.islands.append(island)
		group.islands.append(island.id)
	arch.groups = arch.groups.filter(func(group): return not group.islands.is_empty())
	var home_group: String = arch.islands[0].group
	arch.groups.sort_custom(func(a, b): return a.id == home_group and b.id != home_group)
	_mutex.lock()
	if not _cache.has(key):
		while _recent.size() >= CACHE_LIMIT:
			_cache.erase(_recent.pop_front())
		_cache[key] = arch
		_recent.append(key)
	_mutex.unlock()
	return arch.duplicate(true)

static func _chunk_footprint(bounds: Rect2i) -> Rect2i:
	var first = WorldData.chunk_at(bounds.position)
	var last = WorldData.chunk_at(bounds.end - Vector2i.ONE)
	return Rect2i(first, last - first + Vector2i.ONE)

static func reservation_at(arch: Dictionary, chunk: Vector2i) -> int:
	var local: Vector2i = chunk - arch.chunk_origin
	var size: Vector2i = arch.chunk_size
	if local.x < 0 or local.y < 0 or local.x >= size.x or local.y >= size.y:
		return 0
	return arch.chunk_domains[local.y * size.x + local.x]

# Terrain identity follows the shared elevation lattice, never domain borders.
# Batched sampling uses TerrainKernel.feature_grid; this is for sparse lookups.
static func landform_at(arch: Dictionary, point: Vector2i) -> int:
	var local: Vector2i = point - arch.field_origin
	var size: Vector2i = arch.field_size
	if local.x < 0 or local.y < 0 or local.x >= (size.x - 1) * OceanElevation.GRID or local.y >= (size.y - 1) * OceanElevation.GRID:
		return 0
	var x = local.x / OceanElevation.GRID
	var y = local.y / OceanElevation.GRID
	var tx = float(local.x % OceanElevation.GRID) / OceanElevation.GRID
	var ty = float(local.y % OceanElevation.GRID) / OceanElevation.GRID
	var strongest = 0.0
	var code = 0
	for dy in range(2):
		for dx in range(2):
			var index = (y + dy) * size.x + x + dx
			var weight = (tx if dx else 1 - tx) * (ty if dy else 1 - ty) * maxf(0.0, arch.elevation[index])
			if arch.field_features[index] != 0 and weight > strongest:
				strongest = weight
				code = arch.field_features[index]
	return code
