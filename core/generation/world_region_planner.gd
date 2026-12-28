class_name WorldRegionPlanner
extends RefCounted

const CELL_SPAN = 24576
const ANCHOR_JITTER = 6000
const MIN_SEPARATION = 18000
const REACH = 6400
const SEED_NAMESPACES = {WorldRegionPlan.Kind.ARCHIPELAGO: "regional-geography-v3"}

static func address_at(cell: Vector2i) -> Vector2i:
	return Vector2i(WorldTypes.floor_div(cell.x + CELL_SPAN / 2, CELL_SPAN), WorldTypes.floor_div(cell.y + CELL_SPAN / 2, CELL_SPAN))

static func query(area: Rect2i, seed_value: int, profile: TerrainGenerationProfile, kind: int = -1) -> Array[WorldRegionPlan]:
	var result: Array[WorldRegionPlan] = []
	if not area.has_area():
		return result
	var first = address_at(area.position - Vector2i.ONE * (REACH + ANCHOR_JITTER))
	var last = address_at(area.end + Vector2i.ONE * (REACH + ANCHOR_JITTER))
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var region = at(Vector2i(x, y), seed_value, profile)
			if region != null and (kind == -1 or region.kind == kind) and region.bounds.intersects(area):
				result.append(region)
	return result

static func at(address: Vector2i, seed_value: int, profile: TerrainGenerationProfile) -> WorldRegionPlan:
	if absi(address.y) >= WorldGeography.HALF_HEIGHT / CELL_SPAN: return null
	# Bound addresses before multiplication; untrusted lookups cannot overflow.
	if maxi(absi(address.x), absi(address.y)) > WorldTypes.OCEAN_COORD_LIMIT / CELL_SPAN:
		return null
	var anchor = _proposal(address, seed_value, profile)
	if anchor.kind < 0 or absi(anchor.center.x) + REACH > WorldTypes.OCEAN_COORD_LIMIT or absi(anchor.center.y) + REACH > WorldTypes.OCEAN_COORD_LIMIT:
		return null
	# A local priority minimum is independent of loading order. Region kinds
	# share spacing and stable priority; empty cells remain open ocean.
	for y in range(-1, 2):
		for x in range(-1, 2):
			var neighbour = address + Vector2i(x, y)
			if neighbour == address:
				continue
			var other = _proposal(neighbour, seed_value, profile)
			if other.kind < 0 or Vector2(anchor.center - other.center).length_squared() >= MIN_SEPARATION * MIN_SEPARATION:
				continue
			if other.kind < anchor.kind or other.kind == anchor.kind and (other.priority < anchor.priority or other.priority == anchor.priority and neighbour < address):
				return null
	var salt: String = SEED_NAMESPACES[anchor.kind]
	var identity = Vector2i(WorldTypes.floor_div(WorldGeography.wrap_x(address.x*CELL_SPAN),CELL_SPAN),address.y)
	var region_seed = GenerationSeed.random_for(seed_value, identity, salt).randi_range(0, 2147483647)
	var plan = WorldRegionPlan.new(address, anchor.kind, region_seed, anchor.center, REACH)
	plan.id = "%d:%d" % [identity.x,identity.y]
	return plan

static func _proposal(address: Vector2i, seed_value: int, profile: TerrainGenerationProfile) -> Dictionary:
	var identity = Vector2i(WorldTypes.floor_div(WorldGeography.wrap_x(address.x*CELL_SPAN),CELL_SPAN),address.y)
	var rng = GenerationSeed.random_for(seed_value, identity, "anchors-v2")
	var land = (rng.randf() <= minf(0.85, profile.ocean_density * 0.72) or identity == Vector2i.ZERO) and absi(address.y) < WorldGeography.HALF_HEIGHT / CELL_SPAN
	var center = address * CELL_SPAN + Vector2i(rng.randi_range(-ANCHOR_JITTER, ANCHOR_JITTER), rng.randi_range(-ANCHOR_JITTER, ANCHOR_JITTER))
	var priority = -1 if identity == Vector2i.ZERO else rng.randi()
	var kind = WorldRegionPlan.Kind.ARCHIPELAGO if land else -1
	return {"kind": kind, "center": center, "priority": priority}
