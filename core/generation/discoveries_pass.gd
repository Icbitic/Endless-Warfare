extends GenerationStage

# A final, visual pass. Choose on the whole landmass so routes and clearings
# do not reset at chunk edges. Existing plants, roads and rooms always win.
const Art = preload("res://core/world/settlement_art.gd")
const R = WorldClimate.Region
const T = WorldTypes.Tile
const L = WorldTypes.Layer
const SIDE = WorldTypes.CHUNK_SIZE
const PACE = 23
const TURNS = [Vector2i.RIGHT, Vector2i(1,1), Vector2i.DOWN, Vector2i(-1,1),
	Vector2i.LEFT, Vector2i(-1,-1), Vector2i.UP, Vector2i(1,-1)]

# A trade or an earlier journey leaves a short sequence of related stops.
# A trip starts near a surviving site when possible. Some uninhabited
# islands have only traces of a visitor, others have none at all.
const JOURNEYS = {
	"survey": ["survey", "camp", "signal"],
	"pilgrims": ["gate", "offering", "waystone"],
	"botanist": ["herbs", "camp", "water-stop"],
	"relay": ["crossroads", "cart", "camp"],
	"watch": ["signal", "waystone", "survey"],
	"potters": ["kiln", "water-stop", "potter"],
	"timber": ["woodpile", "cart", "timber"],
	"fruit": ["orchard", "old-well", "gathering"],
	"dye": ["bleaching", "water-stop", "herbs"],
	"grain": ["mill", "cart", "harvest"],
	"shore": ["net-mending", "camp", "cache"],
	"stores": ["cache", "waystone", "camp"],
}
const FROM_TOWN = {
	"pilgrims": ["lost_sanctuary", "cloister", "way_chapel", "high_cairn"],
	"watch": ["tide_fort", "lightkeepers_hut", "storm_watch", "signal_camp", "winter_station"],
	"relay": ["relay_station", "toll_house", "burned_inn", "caravan_court"],
	"timber": ["woodlot", "timber_wharf", "timber_post", "wheelwright"],
	"potters": ["lime_kiln", "kiln_terraces", "potters_close"],
	"shore": ["slipway", "netmakers_cove", "smokehouse_bay", "sail_loft"],
	"stores": ["ice_store", "salt_works"],
	"grain": ["mill_court", "harvest_croft", "mill_yard", "bakehouse"],
	"fruit": ["palm_market", "fruit_press"],
	"dye": ["indigo_yard", "wash_green"],
	"botanist": ["market_garden", "field_press"],
	"survey": ["chart_camp"],
}
const TRACKS = {
	R.EQUATORIAL: ["survey", "pilgrims", "botanist", "watch", "shore", "fruit", "dye"],
	R.SUBTROPICAL: ["survey", "pilgrims", "botanist", "relay", "potters", "fruit", "shore"],
	R.TEMPERATE: ["survey", "pilgrims", "botanist", "relay", "watch", "timber", "potters", "grain", "shore"],
	R.COLD: ["survey", "pilgrims", "relay", "watch", "timber", "shore", "stores"],
	R.POLAR: ["survey", "pilgrims", "watch", "stores"],
}

# Follow the same bands of bedrock as the exposed ground and the chart.
# Each row runs from high exposed stone to a seep and a coastal outcrop.
const D = TerrainHabitat.District
const B = TerrainHabitat.Bedrock
const BEDROCK = {
	B.SANDSTONE: [["hoodoo","ridge","scree"], ["spring","ledge"], ["tor","shelter"]],
	B.LIMESTONE: [["shelter","fossil","scree"], ["travertine","spring"], ["fossil","ledge"]],
	B.VOLCANIC: [["outcrop","fissure","scree"], ["mudpot","spring"], ["pillow-lava","outcrop"]],
}
const BRUSH = [
	["tree-fern","buttress","bromeliad","hollow","heartwood"],
	["yucca","prickly-pear","aloe-bloom"],
	["bracket-stump","thorn-rose","heartwood","windthrow"],
	["bracket-stump","cloudberry-mound","windthrow","erratic"],
	["erratic","ice-lens","cloudberry-mound"],
]

const SCENES = {
	"travertine": ["travertine"],
	"mudpot": ["mudpot"],
	"salt-crust": ["salt-crust"],
	"hoodoo": ["hoodoo",["scree"]],
	"scree": ["scree"],
	"pillow-lava": ["pillow-lava"],
	"erratic": ["erratic"],
	"ice-lens": ["ice-lens"],
	"fossil": ["fossil"],
	"tree-fern": ["tree-fern"],
	"buttress": ["buttress"],
	"bromeliad": ["bromeliad"],
	"yucca": ["yucca"],
	"prickly-pear": ["prickly-pear"],
	"aloe-bloom": ["aloe-bloom"],
	"bracket-stump": ["bracket-stump"],
	"thorn-rose": ["thorn-rose"],
	"cloudberry-mound": ["cloudberry-mound"],
	# Focal object, then alternatives for each smaller cluster.
	"shelter": ["rock-shelter", ["shelf-rock"]],
	"spring": ["wellspring", ["shelf-rock"]],
	"ledge": ["shelf-rock", ["shelf-rock"]],
	"tor": ["stacks", ["shelf-rock"]],
	"ridge": ["spire", ["shelf-rock"]],
	"outcrop": ["basalt", ["stacks"], ["shelf-rock"]],
	"fissure": ["stacks", ["basalt"]],
	"heartwood": ["nurse-log"],
	"hollow": ["nurse-log", ["drift-root"]],
	"windthrow": ["drift-root"],
	"survey": ["survey-tripod", ["chart-board", "trail-map"], ["crate", "parcel"]],
	"camp": ["trail-tent", ["fire-ring"], ["basket", "woodpile", "sack"]],
	"signal": ["fallen-signal", ["beams"]],
	"waystone": ["waystone", ["rubble"]],
	"gate": ["arch", ["column"], ["rubble", "debris"]],
	"offering": ["stone-lantern", ["urns", "jugs"], ["stele"]],
	"herbs": ["washtub", ["herb-pot", "kitchen-herbs"], ["basket"]],
	"water-stop": ["hand-pump", ["pail", "ewer"], ["planks", "seat"]],
	"cart": ["cart", ["broken-axle"], ["crate", "sack", "barrel"]],
	"crossroads": ["guidepost", ["seat", "bench"]],
	"kiln": ["kiln", ["woodpile"], ["urns"]],
	"potter": ["wheel", ["jugs"], ["tool-pot"]],
	"woodpile": ["sawhorse", ["cut-logs"], ["planks", "trestle"]],
	"timber": ["chopping-block", ["hatchet", "cut-logs"]],
	"old-well": ["well", ["pail", "ewer"], ["bench"]],
	"orchard": ["ladder", ["basket"], ["sack", "crate"]],
	"gathering": ["mango-basket", ["sack", "crate"], ["citrus"]],
	"bleaching": ["dye-rail", ["washtub"], ["linens"]],
	"mill": ["millstone", ["sack"], ["planks"]],
	"harvest": ["sheaf", ["barrow"], ["sheaf"]],
	"net-mending": ["net", ["coil"], ["posts", "casks"]],
	"cache": ["casks", ["planks", "beams"], ["crate", "coil"]],
}

func _init() -> void:
	super(&"discoveries", [&"roofs"])

func generate(run: TerrainGenerationRun) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var c := run.context
	if c.climate.is_empty(): return result
	if c.land_cells < 512 or run.heights.size() != c.land.size(): return result
	var habitat := c.habitat()
	var region: int = c.climate.get("region", R.TEMPERATE)
	for island in c.islands:
		if island.cells < 512: continue
		var rng := c.random(819 + island.id)
		var n := clampi(roundi(island.cells / rng.randf_range(1950.0, 2850.0)), 1, 32)
		var trip := _journey(c, island.id, region, rng)
		var route: Array = trip.get("steps", [])
		var pool := _candidates(run, island, habitat, rng, n)
		var counts = [0,0,0,0,0,0]
		var previous: Vector2i = trip.get("start", Vector2i(-1,-1))
		var step := 0
		var seen := {}
		for slot in n:
			if pool.is_empty(): break
			var track := step < route.size() and (slot % 2 == 0 or n - slot <= route.size() - step)
			var chosen: Dictionary = {}
			var scene: String
			if track:
				scene = route[step]
				step += 1
				chosen = _pick(pool, scene, previous, run.world)
			if chosen.is_empty():
				track = false
				var selected := _landmark(pool, seen, counts)
				if selected < 0: break
				chosen = pool[selected]
				scene = chosen.options.back()
				seen[scene] = true
			var p: Vector2i = chosen.cell
			var district: int = chosen.district
			if track: previous = p
			counts[district] += 1
			var items := _stage(run, p, scene, rng)
			for item in items: seen[item.kind] = true
			result.append({"cell":p, "kind":scene, "items":items, "island":island.id,
				"district":district, "journey":trip.name if track else ""})
			# Consume nearby openings in either case. Neighbouring locations
			# should remain distinct when the camera is close to the ground.
			pool = pool.filter(func(site): return p.distance_squared_to(site.cell) >= PACE * PACE)
	return result

static func _journey(c: TerrainGenerationContext, island: int, region: int, rng: RandomNumberGenerator) -> Dictionary:
	if c.profile.ruin_density <= 0.0 or c.profile.max_ruins == 0: return {}
	var sites := c.ruins.filter(func(site): return site.island == island)
	# A bivouac is the only human footprint on its island.
	if sites.is_empty() or sites[0].get("camp", false): return {}
	if sites.is_empty() and rng.randf() < 0.65: return {}
	var choices: Array = TRACKS[region]
	var name: String = choices[rng.randi_range(0,choices.size()-1)]
	var start := Vector2i(-1,-1)
	if not sites.is_empty():
		var base: Dictionary = sites[rng.randi_range(0,sites.size()-1)]
		start = base.bounds.get_center()
		for trade in FROM_TOWN:
			if base.blueprint in FROM_TOWN[trade]:
				name = trade
				break
	return {"start":start, "name":name, "steps":JOURNEYS[name]}

static func _candidates(run: TerrainGenerationRun, island: Dictionary, habitat: TerrainHabitat,
		rng: RandomNumberGenerator, quota: int) -> Array[Dictionary]:
	var c := run.context
	var points: Array[Dictionary] = []
	var area: Rect2i = island.bounds.grow(-1)
	if not area.has_area(): return points
	var limit := 10 + quota * 6
	var keep_out: Array[Rect2i] = []
	for site in c.ruins: keep_out.append(site.bounds.grow(12))
	for site in run.reports.tideline: keep_out.append(Rect2i(site.cell,Vector2i.ONE).grow(15))
	for attempt in maxi(100,quota * 70):
		if points.size() >= limit: break
		var p := area.position + Vector2i(rng.randi_range(0,area.size.x-1),rng.randi_range(0,area.size.y-1))
		var i := p.x + p.y * c.size
		if c.land[i] == 0 or c.island_ids[i] != island.id or habitat.coast_distance[i] < 2: continue
		if c.reserved(p,6) or run.world.get_cell(p.x,p.y,L.TERRAIN) == T.SAND: continue
		if not _fits(run.world,p): continue
		if run.world.get_cell(p.x, p.y + 2, L.PLANT) == T.TREE: continue
		if keep_out.any(func(box):return box.has_point(p)): continue
		var shade := 0
		for d: Vector2i in TURNS:
			if run.world.get_cell(p.x+d.x*3,p.y+d.y*3,L.PLANT) == T.TREE: shade += 1
		var h := run.heights[i]
		var slope := maxf(absf(run.heights[i-1] - run.heights[i+1]),absf(run.heights[i-c.size] - run.heights[i+c.size]))
		var address = run.world.climate_offset + p
		var seed_value = run.world.climate_seed
		var place := TerrainKernel.island_landscape(address, seed_value, h, habitat.coast_distance[i]+1, habitat.pool_distance[i]+1)
		var site := {"cell":p, "district":place.x, "high":h, "wet":habitat.moisture[i], "bank":habitat.pool_distance[i],
			"coast":habitat.coast_distance[i], "trees":shade, "slope":slope, "tie":rng.randf()}
		var zone := WorldClimate.woodland_region(address,seed_value)
		if zone == R.SUBTROPICAL and WorldClimate.moisture_at(Vector2(address),seed_value) >= WorldClimate.DRY_WOODLAND_MOISTURE:
			zone = R.EQUATORIAL
		site.options = _features(site, zone, BEDROCK[place.y])
		for j in range(site.options.size()-1,0,-1):
			var other = rng.randi_range(0,j)
			var item = site.options[j]
			site.options[j] = site.options[other]
			site.options[other] = item
		points.append(site)
	return points

# Build the shortlist once per site. One patch has a recognisable
# community, even when another patch on this same island is quite different.
static func _features(site: Dictionary, region: int, rock: Array) -> Array:
	var options := []
	var inland: bool = site.coast > 6
	var wood: bool = site.trees > 0
	match site.district:
		D.RIDGE:
			options.append_array(rock[0])
			if region >= R.COLD: options.append("erratic")
		D.STRAND:
			options.append_array(rock[2])
			if region == R.SUBTROPICAL and site.coast <= 6: options.append("salt-crust")
			if site.trees and region < R.POLAR: options.append("windthrow")
		D.FEN:
			if site.bank <= 7 or site.wet > .50:
				options.append_array(rock[1])
			if region == R.COLD or region == R.POLAR: options.append("cloudberry-mound")
			if region == R.EQUATORIAL: options.append("tree-fern")
	if region == R.POLAR and site.district != D.STRAND:
		options.append("ice-lens")
	if site.district in [D.DOWNS,D.GROVE,D.COMMON] or wood and inland:
		for name in BRUSH[region]:
			match name:
				"heartwood","bracket-stump","hollow","windthrow","buttress":
					if not wood: continue
				"tree-fern","bromeliad":
					if not wood and site.district != D.GROVE: continue
				"cloudberry-mound":
					if site.bank > 8 and site.wet < .40: continue
				"aloe-bloom","prickly-pear","yucca","thorn-rose":
					if site.trees > 2 or site.bank <= 4: continue
			options.append(name)
	if options.is_empty():
		options.append_array(rock[2] if not inland else rock[0])
	return options

# Prefer another district on the first walk through the island, then
# quieter corners of the same one. A main drawing appears only once.
static func _landmark(pool: Array[Dictionary], seen: Dictionary, counts: Array) -> int:
	var best := -1
	var score := -INF
	for i in pool.size():
		var s := pool[i]
		while not s.options.is_empty() and seen.has(s.options.back()): s.options.pop_back()
		if s.options.is_empty(): continue
		var rank: float = s.tie - counts[s.district] * 0.36
		if rank > score:
			score = rank
			best = i
	return best

# The three cells immediately above a candidate all have dry, empty
# approaches. A harvesting ladder can lean on a tree one row farther up.
static func _ladder_foot(world: WorldData, p: Vector2i) -> Vector2i:
	for dx in [0, -1, 1]:
		var tree := p + Vector2i(dx, -2)
		if world.get_cell(tree.x, tree.y, L.PLANT) != T.TREE: continue
		if WorldClimate.tree_species(world, tree).begins_with("tropical"):
			return tree + Vector2i.DOWN
	return Vector2i.ZERO

static func _pick(pool: Array[Dictionary], scene: String, previous: Vector2i, world: WorldData) -> Dictionary:
	var best: Dictionary = {}
	var score := -INF
	for s in pool:
		var p: Vector2i = s.cell
		var rank: float = s.tie
		match scene:
			"water-stop", "old-well", "potter", "bleaching", "mill":
				rank += s.wet * 2.0 + (1.5 if s.bank <= 5 else 0.0)
			"woodpile", "timber":
				if s.trees == 0 or s.coast < 4: continue
				rank += 0.5 * s.trees
			"survey", "signal":
				rank += minf(s.high * 0.12, 2.5) + (1.0 if s.coast <= 5 else 0.0) - s.trees * 0.5
			"net-mending", "cache":
				if s.coast > 8: continue
				rank -= s.coast * .35
			"camp", "herbs", "orchard", "gathering":
				if scene == "orchard" and world:
					p = _ladder_foot(world, p)
					if p == Vector2i.ZERO: continue
				rank += (0.65 if s.trees > 0 else 0.0) - s.slope
			_:
				rank -= s.slope * 0.6
		if previous.x >= 0:
			rank -= absf(previous.distance_to(p) - 35.0) * 0.104
		if rank > score:
			score = rank
			best = {"cell":p, "district":s.district}
	return best

static func _fits(world: WorldData, p: Vector2i, small: bool = false) -> bool:
	# Keep the footing dry, the crown out of neighbouring trunks and the
	# approach unobscured. Use the unedited baseline only.
	var radius := 0 if small else 1
	for y in range(p.y-radius,p.y+2):
		for x in range(p.x-radius,p.x+radius+1):
			var at := Vector2i(x,y)
			var coords := WorldData.chunk_at(at)
			var chunk: WorldChunkData = world.chunks.get(coords)
			if not chunk: return false
			var local := at - coords * SIDE
			var i := local.y * SIDE + local.x
			if chunk.terrain[i] == T.WATER or chunk.get_cell(local,L.PLANT) >= 0 or chunk.get_cell(local,L.PATH) >= 0: return false
			if not chunk.settlement.is_empty() and (chunk.settlement[i] or chunk.settlement[i+Art.CELLS]): return false
			if chunk.get_cell(local,L.FLOOR) >= 0 or chunk.get_cell(local,L.WALL) >= 0: return false
	return true

# Small outdoor tools belong within reach of the person using them.
# Keep the old kits and spacing for published islands. A hatchet sprite
# already includes a block, and a carpenter's bench is no seat by a well.
const WORK_GROUPS := {
	"timber": ["chopping-block", ["cut-logs"]],
	"old-well": ["well", ["pail", "ewer"], ["seat", "jugs"]],
	"water-stop": ["hand-pump", ["pail", "ewer"], ["seat", "casks"]],
	"orchard": SCENES.orchard, "potter": SCENES.potter,
	"herbs": SCENES.herbs, "gathering": SCENES.gathering,
}

static func _stage(run: TerrainGenerationRun, p: Vector2i, scene: String, rng: RandomNumberGenerator) -> Array[Dictionary]:
	var close := WORK_GROUPS.has(scene)
	var palette: Array = WORK_GROUPS[scene] if close else SCENES[scene]
	var items: Array[Dictionary] = []
	_place(run.world,p,palette[0],items)
	var direction := rng.randi_range(0,7)
	var side := -1 if direction % 2 else 1
	if scene == "water-stop":
		side = -1 # Under the spout.
	elif close and run.world.get_cell(p.x + 2 * side, p.y + 1, L.PLANT) == T.TREE:
		side = -side
	for slot in range(1,palette.size()):
		if slot == 2 and rng.randf() < 0.22: break
		var variants: Array = palette[slot]
		var kind: String = variants[rng.randi_range(0,variants.size()-1)]
		var pair := close and slot == 1
		var gap := 2 if pair else (4 if close else 5)
		for attempt in (2 if pair else 5):
			var turn := (direction + 3 * (slot-1) + attempt * 5) % 8
			var d: Vector2i = TURNS[turn]
			var offset: Vector2i
			if pair:
				offset = Vector2i(side if attempt == 0 else -side, 1)
			elif close:
				offset = Vector2i(-side * 2, 0) if attempt == 0 else 2 * d
			else:
				var r := rng.randi_range(2,4)
				offset = d * (maxi(2,r-1) if d.x and d.y else r)
				offset += Vector2i(-d.y,d.x) * rng.randi_range(-1,1)
			var at := p + offset
			if items.any(func(other):return other.cell.distance_squared_to(at) < gap): continue
			if run.context.island_at(at) != run.context.island_at(p) or not _fits(run.world,at,kind not in ["column", "stacks", "basalt", "scree", "shelf-rock"]): continue
			_place(run.world,at,kind,items)
			break
	return items

static func _place(world: WorldData, p: Vector2i, kind: String, group: Array[Dictionary]) -> void:
	var owner := WorldData.chunk_at(p)
	var local := p - owner * SIDE
	var id := Art.exterior_id(kind)
	assert(id > Art.YARD and Art.visible(id))
	world.chunks[owner].decorate(local.y*SIDE+local.x,Art.Finish.NONE,id)
	group.append({"cell":p, "kind":kind})
