extends RefCounted

const Villages = preload("res://core/generation/village_plans.gd")
const Sites = preload("res://core/generation/ruined_sites.gd")
const Historic = preload("res://core/generation/historic_sites.gd")
const Work = preload("res://core/generation/working_settlements.gd")
const Camp = preload("res://core/generation/field_camps.gd")
const Street = preload("res://core/generation/market_streets.gd")
const Quarter = preload("res://core/generation/town_quarters.gd")
const R = WorldClimate.Region

# A lane in each of these plans ends at the ocean. Its trade determines
# the small piece of shore equipment left beside the approach.
const WATERFRONT = {
	"netmakers_cove": "net", "timber_wharf": "planks", "smokehouse_bay": "posts",
	"tide_fort": "anchor", "salt_works": "cargo", "lightkeepers_hut": "stone-lantern",
	"slipway": "coil", "ice_store": "crate", "storm_watch": "posts", "sail_loft": "coil",
}

# Only draw the chosen plans. The roof pass reuses the same authored rooms.
static func choices(context: TerrainGenerationContext, large: bool, include_estates: bool = true) -> Array[Dictionary]:
	var climate: int = context.climate.get("region", R.TEMPERATE)
	var kinds: Array = []
	if not large:
		kinds = [Sites.lightkeepers_hut, Sites.slipway, Sites.high_cairn]
		if climate != R.POLAR: kinds.append_array([Sites.way_chapel, Sites.toll_house])
		if climate in [R.SUBTROPICAL, R.TEMPERATE]: kinds.append_array([Sites.lime_kiln, Sites.flock_shelter])
		if climate == R.TEMPERATE: kinds.append(Villages.harvest_croft)
		if climate in [R.COLD, R.POLAR]: kinds.append(Sites.ice_store)
		if climate in [R.EQUATORIAL, R.TEMPERATE, R.COLD]: kinds.append(Sites.woodlot)
	elif climate == R.POLAR:
		# Only exposed signal posts and surviving stores on the ice fringe.
		kinds = [Sites.tide_fort, Sites.lightkeepers_hut, Sites.ice_store, Sites.high_cairn]
	else:
		kinds = [Sites.tide_fort, Sites.burned_inn, Sites.cloister]
		match climate:
			R.EQUATORIAL:
				kinds.append_array([Villages.netmakers_cove, Villages.palm_market, Sites.lost_sanctuary])
			R.SUBTROPICAL:
				kinds.append_array([Villages.kiln_terraces, Villages.caravan_court, Sites.salt_works, Sites.lost_sanctuary])
			R.TEMPERATE:
				kinds.append_array([Villages.village_green, Villages.timber_wharf, Sites.mill_yard])
			R.COLD:
				kinds.append_array([Villages.winter_fold, Villages.smokehouse_bay])
	if large:
		match climate:
			R.EQUATORIAL: kinds.append(Villages.indigo_yard)
			R.SUBTROPICAL: kinds.append(Villages.fruit_press)
			R.TEMPERATE: kinds.append(Villages.mill_court)
			R.COLD: kinds.append(Villages.timber_post)
			R.POLAR: kinds.append(Sites.storm_watch)
	elif climate in [R.COLD, R.POLAR]:
		kinds.append(Sites.storm_watch)
	elif climate in [R.SUBTROPICAL, R.TEMPERATE]:
		kinds.append(Sites.relay_station)
	if large and climate != R.POLAR:
		match climate:
			R.EQUATORIAL: kinds.append(Street.orchard_row)
			R.SUBTROPICAL: kinds.append(Street.potters_gate)
			R.TEMPERATE: kinds.append(Street.bread_market)
			R.COLD: kinds.append(Street.lantern_row)
		kinds.append_array([Quarter.well_close, Quarter.exchange_square, Quarter.guild_yard])
	if not large:
		kinds.append(Camp.chart_camp)
		if climate in [R.COLD, R.POLAR]: kinds.append_array([Camp.signal_camp, Camp.ice_camp, Work.winter_station])
		if climate != R.POLAR:
			kinds.append_array([Camp.field_press, Camp.tide_camp, Work.sail_loft, Work.wheelwright])
		if climate in [R.COLD, R.TEMPERATE, R.EQUATORIAL]: kinds.append(Camp.cutters_camp)
		if climate in [R.TEMPERATE, R.SUBTROPICAL]: kinds.append(Camp.pilgrim_camp)
		if climate in [R.SUBTROPICAL, R.EQUATORIAL]: kinds.append(Camp.shade_camp)
		if climate in [R.EQUATORIAL, R.SUBTROPICAL]:
			kinds.append_array([Work.market_garden, Work.wash_green, Work.potters_close])
		if climate in [R.SUBTROPICAL, R.TEMPERATE, R.COLD]: kinds.append(Work.bakehouse)
		if climate == R.TEMPERATE: kinds.append_array([Work.market_garden, Work.potters_close])
	var choices: Array[Dictionary] = []
	for draw: Callable in kinds:
		choices.append({"id": String(draw.get_method()), "draw": draw})
	# A surviving estate or cabin remains part of the inhabited landscape.
	if include_estates and climate != R.POLAR:
		var classic = RuinBlueprints.large(context.seed_value) if large else RuinBlueprints.small(context.seed_value)
		var original = classic[posmod(context.seed_value, classic.size())]
		choices.append(Historic.furnish(original, large))
	return choices

static func resolve(choice: Dictionary, seed_value: int) -> Dictionary:
	if choice.has("draw"):
		var draw: Callable = choice.draw
		choice.erase("draw")
		choice.merge(draw.call(seed_value))
		if choice.village:
			for building in choice.buildings:
				building.town = choice.id
	return choice

# Look inward from an ocean edge. The central slipway faces open water,
# never a freshwater pond or a landlocked opening in the vegetation.
static func shore_site(context: TerrainGenerationContext, island: int, plan: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var shores = context.shores
	if shores.is_empty(): return {}
	var sea = context.ocean_water()
	var size = context.size
	var width = plan.rows[0].length()
	var height = plan.rows.size()
	var gates: Array[int] = []
	for x in range(width):
		if plan.rows[-1][x] == ":": gates.append(x)
	# Net-drying camps sit back from the beach and have no built landing.
	if plan.id == "tide_camp": gates.append(width / 2)
	assert(not gates.is_empty(), "Waterfront plans need a landing")
	var gate = gates[rng.randi_range(0, gates.size() - 1)]
	var facing = [Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP, Vector2i.RIGHT]
	for _sample in range(8):
		var cell = shores[rng.randi_range(0, shores.size() - 1)]
		if context.island_ids[cell] != island: continue
		var shore = Vector2i(cell % size, cell / size)
		var first = rng.randi_range(0, 3)
		for i in range(4):
			var turns = (first + i) % 4
			var normal: Vector2i = facing[turns]
			var wet = shore + normal
			if not Rect2i(0, 0, size, size).has_point(wet) or not sea[wet.y * size + wet.x]: continue
			var depth = rng.randi_range(5, 10)
			var aligned = true
			for step in range(1, depth + 1):
				var approach = shore - normal * step
				if not context.is_land(approach.x, approach.y):
					aligned = false
					break
			if not aligned: continue
			var local_gate = RuinBlueprints.rotate_cell(Vector2i(gate, height - 1), Vector2i(width, height), turns)
			var dimensions = Vector2i(width, height) if turns % 2 == 0 else Vector2i(height, width)
			var site = {"area": Rect2i(shore - normal * depth - local_gate, dimensions), "rotation": turns}
			if plan.id != "tide_camp": site.landing = shore
			return site
	return {}
