extends RefCounted

const Plan = preload("res://core/generation/settlement_plan.gd")
const F = preload("res://core/world/settlement_art.gd").Finish
const N = Vector2i.UP
const S = Vector2i.DOWN
const E = Vector2i.RIGHT
const W = Vector2i.LEFT

# Each plan has a work flow. The grain cart lane reaches both the mill and
# store, the stairs of the sanctuary face its approach, and the fortified
# landing can only be reached from the guard court.
static func tide_fort(seed_value: int) -> Dictionary:
	var p = Plan.new(29, 26, seed_value)
	p.room(1, 2, 7, 7, E, "tower")
	p.room(21, 2, 7, 7, W, "abandoned")
	p.room(1, 17, 7, 7, E, "store")
	p.room(21, 17, 7, 7, W, "tower")
	p.room(10, 7, 9, 7, S, "lodge", F.TIMBER)
	for x in [3, 25]: p.line(x, 9, x, 16, "#")
	for y in [4, 21]:
		p.line(8, y, 12, y, "#")
		p.line(16, y, 20, y, "#")
	p.lane(14, 0, 14, 5)
	p.lane(8, 5, 20, 5)
	p.lane(9, 5, 9, 20)
	p.lane(19, 5, 19, 20)
	p.lane(8, 20, 20, 20)
	p.lane(14, 14, 14, 25)
	p.prop("flag", 12, 18)
	p.prop("well", 17, 17)
	p.prop("rubble", 12, 6)
	p.prop("anchor", 17, 23)
	p.prop("tower", 6, 13)
	p.yard(4, 9, 5, 8)
	p.yard(11, 15, 8, 9)
	return p.finish("tide_fort", F.SLATE, .24)

static func cloister(seed_value: int) -> Dictionary:
	var p = Plan.new(31, 29, seed_value)
	# A roofed range once enclosed three sides of a planted court.
	RuinBlueprints._building(p.rows, [Rect2i(2, 2, 27, 7), Rect2i(2, 7, 6, 17), Rect2i(23, 7, 6, 17)])
	for x in [9, 21]:
		p.line(x, 3, x, 7, "#")
		p.line(x, 5, x, 5, "+")
	for x in [2, 23]:
		for y in [11, 17]:
			p.line(x + 1, y, x + 4, y, "#")
			p.line(x + 3, y, x + 3, y, "+")
	for x in [7, 23]:
		for y in [14, 20]: p.line(x, y, x, y, "+")
	p.line(15, 8, 15, 8, "+")
	p.lane(15, 9, 15, 28)
	p.lane(8, 14, 22, 14)
	p.lane(8, 20, 22, 20)
	p.line(8, 23, 13, 23, "#")
	p.line(17, 23, 22, 23, "#")
	p.prop("stele", 15, 5)
	p.prop("arch", 11, 25)
	p.prop("ivy-post", 19, 25)
	p.prop("well", 19, 17)
	for x in [10, 20]:
		p.prop("column", x, 11)
		p.prop("rubble", x + 2, 12)
	p.prop("ewer", 25, 10)
	p.prop("debris", 5, 21)
	p.yard(13, 10, 6, 12)
	return p.finish("cloister", F.LIMESTONE, .23)

static func mill_yard(seed_value: int) -> Dictionary:
	var p = Plan.new(27, 23, seed_value)
	# Stepped masonry encloses the old millstone. Only a short section
	# of timber shaft and the stone remain after the sails have fallen.
	RuinBlueprints._building(p.rows, [Rect2i(4, 2, 7, 11), Rect2i(2, 4, 11, 7), Rect2i(3, 3, 9, 9)])
	p.line(7, 12, 7, 12, "+")
	p.prop("millstone", 7, 7)
	p.prop("beams", 5, 10)
	p.prop("wheel", 10, 6)
	p.room(17, 5, 8, 7, S, "grain", F.TIMBER)
	p.lane(7, 13, 7, 16)
	p.lane(21, 12, 21, 16)
	p.lane(7, 16, 26, 16)
	p.lane(15, 16, 15, 22)
	p.fence(2, 16, 2, 21)
	p.fence(3, 21, 10, 21)
	p.prop("barrow", 12, 14)
	p.prop("sack", 10, 15)
	p.prop("sheaf", 6, 19)
	p.prop("rubble", 14, 9)
	p.yard(5, 12, 18, 6)
	return p.finish("mill_yard", F.FIELDSTONE, .19)

static func lost_sanctuary(seed_value: int) -> Dictionary:
	var p = Plan.new(27, 26, seed_value)
	# The outer two rings are open-air terraces, never tiled rooms.
	RuinBlueprints._building(p.rows, [Rect2i(10, 1, 7, 11), Rect2i(6, 4, 15, 7)])
	p.line(13, 11, 13, 11, "+")
	p.lane(13, 12, 13, 25)
	for side in [0, 1]:
		var x = 3 if side == 0 else 23
		var step = 1 if side == 0 else -1
		p.line(x, 6, x, 15, "#")
		p.line(x, 15, x + 6 * step, 15, "#")
		p.line(x + step, 18, x + 7 * step, 18, "#")
		p.prop("column", x + 7 * step, 14)
		p.prop("rubble", x + 4 * step, 17)
		p.prop("column" if side else "ivy-post", x + 7 * step, 21)
		p.prop("jugs", x + 5 * step, 8)
	p.prop("stele", 13, 5)
	p.prop("arch", 17, 24)
	p.yard(10, 11, 7, 12)
	return p.finish("lost_sanctuary", F.LIMESTONE, .31)

static func salt_works(seed_value: int) -> Dictionary:
	var p = Plan.new(32, 23, seed_value)
	p.room(1, 1, 14, 7, S, "store", F.DRIFTWOOD)
	p.room(20, 2, 10, 7, S, "abandoned")
	p.lane(8, 8, 8, 10)
	p.lane(25, 9, 25, 10)
	p.lane(0, 10, 25, 10)
	p.lane(16, 10, 16, 22)
	# Open shallow pans left behind when seawater was no longer carried up.
	for x in [3, 9, 19, 25]:
		p.line(x, 13, x, 19, "#")
		p.line(x + 4, 13, x + 4, 19, "#")
		p.line(x + 1, 19, x + 3, 19, "#")
	p.prop("barrel", 10, 9)
	p.prop("cart", 18, 8)
	p.prop("wheel", 14, 13)
	p.prop("basket", 11, 12)
	p.prop("planks", 20, 22)
	p.yard(2, 8, 28, 14)
	return p.finish("salt_works", F.LIMESTONE, .28)

static func burned_inn(seed_value: int) -> Dictionary:
	var p = Plan.new(27, 24, seed_value)
	RuinBlueprints._building(p.rows, [Rect2i(2, 2, 18, 8), Rect2i(2, 7, 7, 10)])
	p.line(11, 3, 11, 8, "#")
	p.line(11, 6, 11, 6, "+")
	p.line(15, 9, 15, 9, "+")
	p.line(8, 13, 8, 13, "+")
	p.room(19, 14, 7, 8, W, "store", F.TIMBER)
	p.lane(9, 13, 15, 13)
	p.lane(15, 10, 15, 18)
	p.lane(0, 18, 18, 18)
	p.lane(12, 18, 12, 23)
	p.prop("stove", 5, 5)
	p.prop("debris", 9, 7)
	p.prop("table", 16, 5)
	p.prop("seat", 14, 7)
	p.prop("beams", 6, 14)
	p.prop("barrel", 17, 12)
	p.prop("well", 11, 16)
	p.prop("guidepost", 14, 21)
	p.prop("wheel", 18, 20)
	return p.finish("burned_inn", F.FIELDSTONE, .32)

static func lightkeepers_hut(seed_value: int) -> Dictionary:
	var p = Plan.new(16, 15, seed_value)
	p.room(2, 2, 7, 7, S, "cottage", F.DRIFTWOOD)
	p.lane(5, 9, 5, 11)
	p.lane(5, 11, 12, 11)
	p.lane(8, 11, 8, 14)
	p.line(10, 5, 14, 5, "#")
	p.line(14, 6, 14, 9, "#")
	p.prop("beacon" if seed_value & 4 else "signal", 11, 8)
	p.yard(9, 4, 7, 7)
	p.prop("cut-logs", 3, 10)
	p.prop("anchor", 10, 13)
	p.yard(5, 8, 9, 6)
	return p.finish("lightkeepers_hut", F.SLATE, .21)

static func slipway(seed_value: int) -> Dictionary:
	var p = Plan.new(19, 15, seed_value)
	p.room(2, 1, 9, 7, S, "rigging")
	p.lane(6, 8, 6, 14)
	p.fence(13, 3, 17, 3)
	p.fence(17, 4, 17, 8)
	p.prop("planks", 12, 12)
	p.prop("beams", 9, 11)
	p.prop("crane", 14, 7)
	p.yard(11, 4, 7, 7)
	p.prop("basket", 4, 9)
	p.prop("net", 3, 12)
	p.yard(3, 7, 14, 7)
	return p.finish("slipway", F.DRIFTWOOD, .17)

static func way_chapel(seed_value: int) -> Dictionary:
	var p = Plan.new(15, 18, seed_value)
	RuinBlueprints._building(p.rows, [Rect2i(4, 1, 7, 12), Rect2i(2, 4, 11, 6)])
	p.line(7, 12, 7, 12, "+")
	p.lane(7, 13, 7, 17)
	p.prop("stele", 7, 4)
	p.prop("column", 4, 8)
	p.prop("rubble", 10, 8)
	p.prop("seat", 8, 10)
	p.prop("arch", 4, 16)
	return p.finish("way_chapel", F.LIMESTONE, .32)

static func lime_kiln(seed_value: int) -> Dictionary:
	var p = Plan.new(17, 14, seed_value)
	p.room(1, 1, 7, 7, S, "abandoned", F.TERRACOTTA)
	p.lane(4, 8, 4, 10)
	p.lane(0, 10, 12, 10)
	p.line(10, 2, 15, 2, "#")
	p.line(15, 3, 15, 7, "#")
	p.prop("kiln", 12, 6)
	p.prop("rubble", 14, 8)
	p.prop("woodpile", 9, 9)
	p.prop("wheel", 7, 12)
	p.yard(8, 3, 7, 8)
	return p.finish("lime_kiln", F.LIMESTONE, .27)

static func flock_shelter(seed_value: int) -> Dictionary:
	var p = Plan.new(18, 15, seed_value)
	p.room(1, 2, 8, 7, S, "house")
	p.lane(5, 9, 5, 11)
	p.lane(5, 11, 17, 11)
	p.fence(10, 2, 16, 2)
	p.fence(16, 3, 16, 9)
	p.fence(10, 3, 10, 9)
	p.fence(11, 9, 12, 9)
	p.fence(14, 9, 15, 9)
	p.prop("sheaf", 12, 5)
	p.prop("woodpile", 3, 10)
	p.prop("sack", 9, 10)
	p.yard(11, 3, 5, 7)
	return p.finish("flock_shelter", F.FIELDSTONE, .16)

static func woodlot(seed_value: int) -> Dictionary:
	var p = Plan.new(19, 14, seed_value)
	p.room(2, 1, 8, 7, S, "joiner")
	p.lane(6, 8, 6, 10)
	p.lane(0, 10, 11, 10)
	p.lane(11, 10, 11, 13)
	p.prop("beams", 13, 5)
	p.prop("beams", 15, 7)
	p.prop("wheel", 9, 9)
	p.prop("cart", 15, 11)
	p.prop("woodpile", 3, 9)
	p.yard(10, 3, 8, 10)
	return p.finish("woodlot", F.TIMBER, .23)

static func ice_store(seed_value: int) -> Dictionary:
	var p = Plan.new(14, 17, seed_value)
	p.room(3, 1, 8, 10, S, "fish")
	p.lane(7, 11, 7, 16)
	p.line(2, 12, 5, 12, "#")
	p.line(9, 12, 11, 12, "#")
	p.prop("barrel", 4, 14)
	p.prop("crate", 10, 15)
	p.prop("coil", 12, 10)
	return p.finish("ice_store", F.SLATE, .24)

static func high_cairn(seed_value: int) -> Dictionary:
	var p = Plan.new(13, 14, seed_value)
	p.room(2, 2, 9, 7, S, "shrine")
	p.lane(6, 9, 6, 13)
	p.prop("ivy-post", 3, 11)
	p.prop("rubble", 9, 11)
	return p.finish("high_cairn", F.FIELDSTONE, .44)

static func toll_house(seed_value: int) -> Dictionary:
	var p = Plan.new(16, 13, seed_value)
	p.room(3, 1, 9, 6, S, "store", F.TIMBER)
	p.lane(0, 9, 15, 9)
	p.lane(7, 7, 7, 9)
	p.line(2, 7, 2, 8, "#")
	p.line(2, 10, 2, 12, "#")
	p.prop("guidepost", 4, 8)
	p.prop("flag", 13, 7)
	p.prop("barrel", 9, 8)
	return p.finish("toll_house", F.FIELDSTONE, .25)

# The fallen pennant points inland. Follow the landing past it
# to the bell, a weather vane on the windward side and a chart.
static func storm_watch(seed_value: int) -> Dictionary:
	var p = Plan.new(25, 23, seed_value)
	p.room(2, 3, 7, 7, E, "tower")
	p.room(15, 1, 8, 8, W, "lodge", F.TIMBER)
	p.lane(9, 6, 12, 6)
	p.lane(12, 5, 14, 5)
	p.lane(12, 5, 12, 22)
	p.line(2, 11, 7, 11, "#")
	p.line(18, 13, 22, 13, "#")
	p.yard(9, 1, 6, 11)
	p.yard(4, 11, 16, 8)
	p.prop("weather-vane", 4, 15)
	p.prop("storm-bell", 9, 14)
	p.prop("chart-board", 17, 11)
	p.prop("fallen-signal", 16, 17)
	p.prop("crate", 19, 16)
	p.prop("coil", 15, 20)
	p.prop("debris", 22, 11)
	return p.finish("storm_watch", F.SLATE, .31)

# A parcel left behind at a change of wheels. Two gates of the old
# posting house still align with a road through the collapsed yard.
static func relay_station(seed_value: int) -> Dictionary:
	var p = Plan.new(23, 19, seed_value)
	p.room(1, 1, 9, 6, S, "store")
	p.room(13, 2, 8, 6, S, "house", F.TIMBER)
	p.lane(0, 10, 22, 10)
	p.lane(5, 7, 5, 10)
	p.lane(17, 8, 17, 10)
	p.fence(1, 12, 1, 17)
	p.fence(2, 17, 13, 17)
	p.yard(2, 11, 17, 6)
	p.prop("post-bell", 11, 8)
	p.prop("parcel", 3, 8)
	p.prop("broken-axle", 6, 14)
	p.prop("trestle", 8, 14)
	p.prop("cart", 11, 14)
	p.prop("casks", 17, 14)
	p.prop("ivy-post", 21, 13)
	return p.finish("relay_station", F.FIELDSTONE, .32)
