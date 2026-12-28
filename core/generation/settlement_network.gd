extends RefCounted

# Choose the history of the island once. A mill can supply a bakehouse,
# a timber wharf can support a wheelwright. An abandoned place stands alone.
const Catalog = preload("res://core/generation/settlement_catalog.gd")
const R = WorldClimate.Region
const CAMPS = ["chart_camp", "signal_camp", "field_press", "cutters_camp",
	"tide_camp", "shade_camp", "pilgrim_camp", "ice_camp"]
const QUARTERS = ["well_close", "exchange_square", "guild_yard"]
const FACING = [Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP, Vector2i.RIGHT]
const Market = preload("res://core/generation/market_streets.gd")
const NEIGHBOURS = {
	"orchard_row": ["market_garden", "wash_green"],
	"potters_gate": ["potters_close", "market_garden", "wheelwright"],
	"bread_market": ["harvest_croft", "market_garden", "wheelwright"],
	"lantern_row": ["bakehouse", "wheelwright"],
	"netmakers_cove": ["market_garden"],
	"palm_market": ["market_garden", "wash_green", "potters_close"],
	"indigo_yard": ["wash_green"],
	"kiln_terraces": ["potters_close", "wheelwright"],
	"caravan_court": ["wheelwright", "bakehouse", "potters_close"],
	"fruit_press": ["market_garden", "bakehouse"],
	"village_green": ["harvest_croft", "market_garden", "bakehouse", "wheelwright"],
	"timber_wharf": ["wheelwright"],
	"mill_court": ["harvest_croft", "bakehouse"],
	"winter_fold": ["bakehouse", "wheelwright"],
	"smokehouse_bay": ["bakehouse"],
	"timber_post": ["wheelwright"],
}

static func _shuffle(pool: Array, rng: RandomNumberGenerator) -> Array:
	for i in range(pool.size() - 1, 0, -1):
		var j = rng.randi_range(0, i)
		var temp = pool[i]
		pool[i] = pool[j]
		pool[j] = temp
	return pool

const HISTORY_SALT = 307
const CAMP_LIMIT = 0.70
const WORKSHOP_START = 0.78

static func _history(rng: RandomNumberGenerator, density: float) -> float:
	var roll = rng.randf()
	# Density can thin human activity without changing the mix on settled islands.
	return 1.0 - (1.0 - roll) / maxf(density, 0.00001) if density < 1.0 else roll

# Cheap exclusions for the chart. Never infer a site from an offer. The
# placement pass can still reject a village or substitute smaller premises.
static func worth_surveying(seed_value: int, profile: TerrainGenerationProfile, camps: bool, ruins: bool) -> bool:
	var rng = RandomNumberGenerator.new()
	rng.seed = TerrainGenerationContext.stage_seed_for(seed_value, HISTORY_SALT)
	var roll = _history(rng, profile.ruin_density)
	if roll < 0.105: return false
	if roll < CAMP_LIMIT: return camps
	return ruins or roll >= WORKSHOP_START

# A workshop or a camp is a destination in itself on a smaller island.
# Keep the largest plans for a few trading islands with a dry hinterland.
static func itinerary(context: TerrainGenerationContext, target: int) -> Array:
	var rng = context.random(HISTORY_SALT)
	var roll = _history(rng, context.profile.ruin_density)
	var polar = context.climate.get("region", R.TEMPERATE) == R.POLAR
	if roll < (0.20 if polar else 0.105) or (polar and roll >= 0.88): return []
	# The older estates draw every room eagerly. Only survey them when
	# this island actually calls for an abandoned building.
	var small = Catalog.choices(context, false, roll >= CAMP_LIMIT and roll < WORKSHOP_START)
	if roll < CAMP_LIMIT:
		return [_shuffle(small.filter(func(p): return p.id in CAMPS), rng)]
	if roll < WORKSHOP_START:
		var ruins = small.filter(func(p): return not _occupied(p.id))
		if context.size >= 192 and rng.randf() < 0.46:
			var landmarks = Catalog.choices(context, true).filter(func(p): return not _occupied(p.id))
			return [_shuffle(landmarks, rng) + _shuffle(ruins, rng)]
		return [_shuffle(ruins, rng)]
	var yards = small.filter(func(p): return _occupied(p.id) and p.id not in CAMPS)
	_shuffle(yards, rng)
	if polar or roll < 0.88 or context.mainland_cells < 6500 or context.size < 192:
		return [yards]
	var large = Catalog.choices(context, true, false)
	var towns = large.filter(func(p): return NEIGHBOURS.has(p.id) and not Market.DISTRICTS.has(p.id))
	var route = [_shuffle(towns, rng) + yards]
	if roll >= 0.90 and context.mainland_cells >= 13500:
		route[0] = large.filter(func(p): return Market.DISTRICTS.has(p.id)) + route[0]
		# Branch off the original public streets. A trade needs housing
		# and a place to exchange goods before it supports another workshop.
		var blocks = large.filter(func(p): return p.id in QUARTERS)
		var trading = blocks.filter(func(p): return p.id != "guild_yard")
		var quarters = _shuffle(trading, rng) + blocks.filter(func(p): return p.id == "guild_yard")
		var limit = mini(context.profile.max_ruins, clampi(target + rng.randi_range(2, 4), 3, 6))
		for index in range(1, limit):
			var suppliers = _shuffle(yards.duplicate(), rng)
			route.append(suppliers + quarters if index in [2, 5] else quarters + suppliers)
	return route

static func _occupied(id: String) -> bool:
	return id in CAMPS or id in QUARTERS or id in NEIGHBOURS or id in ["winter_station", "sail_loft", "market_garden", "wheelwright",
		"wash_green", "potters_close", "bakehouse", "harvest_croft"]

# Compare a handful of dry sites for each offer. Use the worker's existing
# habitat fields. No second survey or per-frame queries are needed.
static func best_fit(run: TerrainGenerationRun, island: Dictionary, choices: Array, valid: Callable, town: bool) -> Dictionary:
	var c = run.context
	var rng = c.random(439 + c.ruins.size())
	var supplied = c.ruins.map(func(site): return site.blueprint)
	for choice in choices:
		if not supplied.is_empty():
			if choice.id in supplied: continue
			# A market already has stalls, and the northern street already
			# has both trades in the guild yard.
			if choice.id == "exchange_square" and Market.DISTRICTS.has(supplied.front()): continue
			if choice.id == "guild_yard" and supplied.front() == "lantern_row": continue
			if choice.id not in QUARTERS and choice.id not in NEIGHBOURS.get(supplied.front(), []): continue
			var extra = _neighbour(run, Catalog.resolve(choice, c.seed_value), valid, rng)
			if not extra.is_empty(): return extra
			continue
		var plan := Catalog.resolve(choice, c.seed_value)
		var size = Vector2i(plan.rows[0].length(), plan.rows.size())
		var gates = _gates(plan) if town else []
		var best = {}
		var score = -INF
		var accepted = 0
		var coast = plan.id in Catalog.WATERFRONT or plan.id == "tide_camp"
		for attempt in (120 if town else (14 if coast else 32)):
			var fit: Dictionary
			if coast:
				fit = Catalog.shore_site(c, island.id, plan, rng)
				if fit.is_empty(): continue
			else:
				var rotation = rng.randi_range(0, 3)
				var span = size if rotation % 2 == 0 else Vector2i(size.y, size.x)
				var bounds: Rect2i = island.bounds.grow(-3)
				if bounds.size.x < span.x or bounds.size.y < span.y: continue
				var origin = Vector2i(rng.randi_range(bounds.position.x, bounds.end.x - span.x),
					rng.randi_range(bounds.position.y, bounds.end.y - span.y))
				fit = {"area": Rect2i(origin, span), "rotation": rotation}
			if c.island_at(fit.area.get_center()) != island.id or not valid.call(c, fit.area): continue
			var quality = _suitability(run, plan.id, fit.area)
			if town: quality += _room_to_grow(c, fit.area, gates, fit.rotation)
			if quality > score:
				best = fit
				score = quality
			accepted += 1
			if accepted >= (20 if town else 5): break
		if not best.is_empty():
			best.plan = plan
			return best
	return {}

# A settlement on a narrow headland can have space for the first buildings
# but leave no room for the rest. Probe the land just beyond its roads.
static func _room_to_grow(c: TerrainGenerationContext, area: Rect2i, gates: Array, turns: int) -> float:
	var score = 0.0
	var size = area.size if turns % 2 == 0 else Vector2i(area.size.y, area.size.x)
	for entry in gates:
		var d: Vector2i = FACING[(entry.z + turns) % 4]
		var p = area.position + RuinBlueprints.rotate_cell(Vector2i(entry.x,entry.y),size,turns)
		var right = Vector2i(-d.y,d.x)
		for shift in [0,-12,12]:
			var end = p + d * 24 + right * shift
			if c.reserved(end,20): continue
			var clear = true
			for offset in [Vector2i.ZERO,Vector2i(13,11),Vector2i(-13,11),Vector2i(13,-11),Vector2i(-13,-11)]:
				if not c.is_land(end.x+offset.x,end.y+offset.y):
					clear = false
					break
			if clear:
				score += 1.0 if not shift else 0.35
	return score

static func _gates(plan: Dictionary) -> Array[Vector3i]:
	var gates: Array[Vector3i] = []
	var size = Vector2i(plan.rows[0].length(),plan.rows.size())
	for i in 4:
		var face: Vector2i = FACING[i]
		var start = Vector2i(maxi(0, face.x) * (size.x-1), maxi(0, face.y) * (size.y-1))
		for n in (size.x if face.y else size.y):
			var p = start + (Vector2i.RIGHT if face.y else Vector2i.DOWN) * n
			if plan.rows[p.y][p.x] == ":": gates.append(Vector3i(p.x,p.y,i))
	return gates

# Rotate one public street toward a free gate on a neighbouring block.
# Keep the short walk dry and favour a compact cluster around the first site.
static func _neighbour(run: TerrainGenerationRun, plan: Dictionary, valid: Callable, rng: RandomNumberGenerator) -> Dictionary:
	var c := run.context
	var size = Vector2i(plan.rows[0].length(), plan.rows.size())
	var hub: Vector2i = c.ruins[0].bounds.get_center()
	var gates = _gates(plan)
	var best = {}
	var score = -INF
	for gate in c.ruin_path_exits:
		var p: Vector2i = gate.position
		var step: Vector2i = gate.direction
		var span = rng.randi_range(8, 14)
		var end = p + step * span
		var walk = Rect2i(p + step, Vector2i.ONE).expand(end - step)
		if c.ruins.any(func(site): return site.bounds.intersects(walk) or walk.has_point(site.get("landing", p))): continue
		var passable = true
		for n in range(1, span):
			var cell := p + step * n
			if not c.is_land(cell.x,cell.y) or c.reserved(cell,8):
				passable = false
				break
		if not passable: continue
		var side = Vector2i(-step.y, step.x)
		for entry in gates:
			var turns = posmod(FACING.find(-step) - entry.z, 4)
			var dimensions = size if turns % 2 == 0 else Vector2i(size.y, size.x)
			var origin = end - RuinBlueprints.rotate_cell(Vector2i(entry.x,entry.y), size, turns)
			for shift in [0, 7, -7, 15, -15]:
				var area = Rect2i(origin + side * shift, dimensions)
				if not valid.call(c,area): continue
				var quality = _suitability(run,plan.id,area) - hub.distance_to(area.get_center()) / 90.0 - absf(shift) * 0.025
				if quality > score:
					score = quality
					best = {"plan": plan, "area": area, "rotation": turns}
				break
	return best

static func _suitability(run: TerrainGenerationRun, id: String, area: Rect2i) -> float:
	var c := run.context
	var ground := c.habitat()
	var mid := area.get_center()
	var i := mid.y * c.size + mid.x
	var rise := 0.0
	var uneven := 0.0
	if run.heights.size() == c.land.size():
		rise = run.heights[i]
		for p in [area.position, area.end - Vector2i.ONE, Vector2i(area.position.x, area.end.y - 1),
				Vector2i(area.end.x - 1, area.position.y)]:
			uneven = maxf(uneven, absf(run.heights[p.y*c.size+p.x] - rise))
	match id:
		"chart_camp", "signal_camp", "high_cairn", "storm_watch": return rise - uneven
		"tide_camp": return -ground.coast_distance[i] - uneven
		"ice_camp", "shade_camp", "winter_station": return ground.shelter[i] - uneven
		"market_garden", "field_press", "harvest_croft", "wash_green", "indigo_yard", "mill_court":
			return ground.moisture[i] - uneven - minf(ground.pool_distance[i], 32) / 48.0
		"potters_close", "kiln_terraces", "caravan_court":
			return -ground.moisture[i] - uneven
	return -uneven + ground.shelter[i] * 0.08
