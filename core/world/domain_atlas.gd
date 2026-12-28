class_name DomainAtlas
extends RefCounted

# Geography fixes domain IDs permanently. Placement and epoch are stored in SQL.
const OCEAN_BLOCK_CHUNKS = 32
const COASTAL_REACH = DomainEnvelope.COASTAL_REACH_TILES
const WATER_REACH = DomainEnvelope.SHELF_REACH_TILES
# Axis-aligned chart/search bounds, never a circular ownership envelope.
const OWNERSHIP_REACH = WorldRegionPlanner.REACH + WATER_REACH + WorldTypes.CHUNK_SIZE
const CACHE_LIMIT = 32
const HOME_PAGE_SIZE = 16
const HOME_REGION_COUNT = 32 * 7 # Columns times inhabited latitude rows.
const HOME_PAGE_COUNT = HOME_REGION_COUNT / HOME_PAGE_SIZE
var seed_value: int
var profile: TerrainGenerationProfile
var _arches: Dictionary = {}
var _partitions: Dictionary = {}
var _coasts: Dictionary = {}
var _order: Array[Vector2i] = []
var _sites: Dictionary = {}
var _site_order: Array[Vector2i] = []

func _init(seed_number: int = 12345, settings: TerrainGenerationProfile = null):
	seed_value = seed_number
	profile = settings if settings else TerrainGenerationProfile.new()

func archipelago(address: Vector2i) -> Dictionary:
	if not _arches.has(address):
		_arches[address] = ArchipelagoAtlas.archipelago(address, seed_value, profile)
	cache_archipelago(address, _arches[address])
	return _arches[address]

func cache_archipelago(address: Vector2i, value: Dictionary) -> void:
	_arches[address] = value
	_order.erase(address)
	_order.append(address)
	if _order.size() > CACHE_LIMIT:
		var oldest = _order.pop_front()
		_arches.erase(oldest)
		_partitions.erase(oldest)
		_coasts.erase(oldest)

func cached_partition(address: Vector2i) -> Dictionary:
	return _partitions.get(address, {})

func cached_archipelago(plan: WorldRegionPlan) -> Dictionary:
	var address = plan.address
	if _arches.has(address):
		return _arches[address]
	var result = WorldRegions.cached(plan, seed_value, profile)
	if not result.is_empty():
		cache_archipelago(address, result)
	return result

func cache_geography(address: Vector2i, arch: Dictionary, value: Dictionary) -> void:
	cache_archipelago(address, arch)
	_partitions[address] = value
	_coasts.erase(address)

func cache_coast(arch: Dictionary, code: int, claims: Dictionary) -> void:
	cache_archipelago(arch.address, arch)
	if not _coasts.has(arch.address):
		_coasts[arch.address] = {"islands": {}, "owners": {}}
	var coast: Dictionary = _coasts[arch.address]
	coast.islands[code] = true
	coast.owners.merge(claims)

# Choose a nearby island to sample on a worker. Only its finished geometry
# can establish a coastal claim. This search by itself never routes a chunk.
func coast_candidate(arch: Dictionary, coords: Vector2i) -> int:
	var known: Dictionary = _coasts.get(arch.address, {}).get("islands", {})
	for offset in DomainPartition.coastal_offsets:
		var owner = ArchipelagoAtlas.reservation_at(arch, coords + offset)
		if owner and not known.has(owner): return owner
	return 0

func ownership_sites(coords: Vector2i) -> Array:
	var center = coords * 32 + Vector2i.ONE * 16
	var address = WorldRegionPlanner.address_at(center)
	if not _sites.has(address):
		var area = Rect2i(address * WorldRegionPlanner.CELL_SPAN - Vector2i.ONE * (WorldRegionPlanner.CELL_SPAN / 2), Vector2i.ONE * WorldRegionPlanner.CELL_SPAN)
		_sites[address] = WorldRegionPlanner.query(area.grow(WATER_REACH + WorldTypes.CHUNK_SIZE), seed_value, profile, WorldRegionPlan.Kind.ARCHIPELAGO)
	_site_order.erase(address)
	_site_order.append(address)
	while _site_order.size() > CACHE_LIMIT:
		_sites.erase(_site_order.pop_front())
	var result = []
	for candidate in _sites[address]:
		if candidate.bounds.grow(WATER_REACH + 32).has_point(center):
			result.append(candidate)
	return result

func cache_partition(address: Vector2i, value: Dictionary) -> void:
	archipelago(address)
	_partitions[address] = value
	_coasts.erase(address)

func partition(address: Vector2i) -> Dictionary:
	var arch = archipelago(address)
	if arch.is_empty():
		return {}
	if not _partitions.has(address):
		_partitions[address] = DomainPartition.create(arch, seed_value, profile)
		_coasts.erase(address)
	return _partitions[address]

func ownership_candidates(coords: Vector2i) -> Array:
	var result = []
	for candidate in ownership_sites(coords):
		result.append(archipelago(candidate.address))
	return result

func domain_for_chunk(coords: Vector2i) -> String:
	var candidates = ownership_candidates(coords)
	var cold = []
	# Warm ownership is an indexed read, independent of island count. Only cold
	# plans need the reservation lookup before water geography is available.
	for arch in candidates:
		var cached = cached_partition(arch.address)
		if cached.is_empty():
			cold.append(arch)
			continue
		var owner = DomainPartition.owner_at(cached, coords)
		if owner != 0:
			return "island:" + arch.islands[owner - 1].id
	var reserved = known_domain(coords, cold)
	if not reserved.is_empty():
		return reserved
	for arch in cold:
		var owner = DomainPartition.owner_at(partition(arch.address), coords)
		if owner != 0:
			return "island:" + arch.islands[owner - 1].id
	var block = Vector2i(WorldTypes.floor_div(coords.x, OCEAN_BLOCK_CHUNKS), WorldTypes.floor_div(coords.y, OCEAN_BLOCK_CHUNKS))
	return "ocean:%d:%d" % [block.x, block.y]

func known_domain(coords: Vector2i, candidates: Array) -> String:
	for arch in candidates:
		var coast: Dictionary = _coasts.get(arch.address, {})
		if not coast.is_empty() and coast.owners.has(coords):
			return "island:" + arch.islands[coast.owners[coords] - 1].id
	return reserved_domain(coords, candidates)

static func reserved_domain(coords: Vector2i, candidates: Array) -> String:
	# Reserved land footprints cannot change owner during water allocation.
	# Their identity is available before expensive shelf planning completes.
	for arch in candidates:
		var owner = ArchipelagoAtlas.reservation_at(arch, coords)
		if owner != 0:
			return "island:" + arch.islands[owner - 1].id
	return ""

func candidates() -> Array:
	var result = []
	# Expand a deterministic planning area. Small islands remain unclaimed.
	for ring in range(3):
		for y in range(-ring, ring + 1):
			for x in range(-ring, ring + 1):
				if maxi(absi(x), absi(y)) != ring:
					continue
				var arch = archipelago(Vector2i(x, y))
				for island in arch.get("islands", []):
					result.append({"island": island.id, "center": [island.center.x, island.center.y], "archipelago": arch.id})
	return result

func candidate_page(page: int) -> Array:
	if page < 0 or page >= HOME_PAGE_COUNT: return []
	return _candidates(page * HOME_PAGE_SIZE, HOME_PAGE_SIZE)

func candidate_region(region: int) -> Array:
	if region < 0 or region >= HOME_REGION_COUNT: return []
	return _candidates(region, 1)

func _candidates(start: int, count: int) -> Array:
	var result = []
	# Visit each canonical region once, nearest first. A cylindrical world has
	# finite capacity; wrapping must never offer a second claim on one island.
	var position = 0
	for index in range(1089):
		var candidate = _spiral_address(index)
		if candidate.x < -16 or candidate.x >= 16 or absi(candidate.y) >= 4: continue
		if position >= start:
			for island in archipelago(candidate).get("islands", []):
				result.append({"island": island.id, "center": [island.center.x, island.center.y], "archipelago": island.archipelago})
		position += 1
		if position == start + count: break
	return result

static func _spiral_address(index: int) -> Vector2i:
	if index == 0:
		return Vector2i.ZERO
	var ring = ceili((sqrt(float(index + 1)) - 1.0) * 0.5)
	var side = ring * 2
	var step = (side + 1) * (side + 1) - 1 - index
	if step < side:
		return Vector2i(ring - step, -ring)
	if step < side * 2:
		return Vector2i(-ring, -ring + step - side)
	if step < side * 3:
		return Vector2i(-ring + step - side * 2, ring)
	return Vector2i(ring, ring - step + side * 3)
