extends RefCounted

# Small working places can stand on their own, or supply a settlement up
# the road. Every road out of a yard starts at its public door. The quiet
# side of the house belongs to the family, the busy side to the trade.
const Plan = preload("res://core/generation/settlement_plan.gd")
const F = preload("res://core/world/settlement_art.gd").Finish
const N = Vector2i.UP
const E = Vector2i.RIGHT
const S = Vector2i.DOWN
const W = Vector2i.LEFT

# Two strips of raised beds share an irrigation pump. The space between
# them stays open for carrying baskets to the house and the little stall.
static func market_garden(seed_value: int) -> Dictionary:
	var p = Plan.new(23, 17, seed_value)
	p.room(1, 1, 8, 7, S, "cottage")
	p.lane(5, 8, 5, 10)
	p.lane(0, 10, 12, 10)
	p.lane(12, 6, 12, 10)
	p.yard(9, 2, 12, 13)
	p.yard(2, 8, 9, 7)
	p.fence(14, 1, 21, 1)
	p.fence(21, 2, 21, 6)
	p.fence(15, 14, 21, 14)
	p.fence(21, 10, 21, 13)
	for x in [15, 17]:
		p.prop("cabbages", x, 4)
		p.prop("radishes", x, 11)
	p.prop("radishes", 19, 4)
	p.prop("cabbages", 19, 11)
	p.prop("hand-pump", 12, 3)
	p.prop("pail", 10, 4)
	p.prop("basket", 14, 8)
	p.prop("barrow", 18, 8)
	p.prop("fruit-stall", 7, 13)
	p.prop("marigolds", 3, 13)
	p.prop("herb-pot", 2, 8)
	return p.finish("market_garden", F.TIMBER, 0.0, true)

# A dyer's cottage at one end of the washing green. The rail beyond
# the copper carries the same colour as the soaking vat.
static func wash_green(seed_value: int) -> Dictionary:
	var p = Plan.new(22, 18, seed_value)
	p.room(2, 2, 8, 7, E, "cottage", F.TIMBER)
	p.room(13, 1, 8, 8, S, "weaver")
	p.lane(10, 5, 11, 5)
	p.lane(11, 5, 11, 17)
	p.lane(11, 10, 17, 10)
	p.lane(17, 9, 17, 10)
	p.yard(1, 9, 19, 7)
	p.prop("well", 3, 12)
	p.prop("ewer", 5, 15)
	p.prop("copper-still", 7, 12)
	p.prop("madder-vat", 8, 15)
	p.prop("madder-rail", 15, 13)
	p.prop("linens", 18, 13)
	p.prop("basket", 14, 15)
	p.prop("spinning-wheel", 11, 2)
	return p.finish("wash_green", F.TERRACOTTA, 0.0, true)

# A tiny bakehouse on a bend in the lane. Customers reach the bread
# counter from outside without crossing the wood cart's approach.
static func bakehouse(seed_value: int) -> Dictionary:
	var p = Plan.new(21, 18, seed_value)
	p.room(1, 2, 8, 7, S, "house", F.TIMBER)
	p.room(8, 1, 10, 8, S, "bakery")
	p.lane(5, 9, 5, 12)
	p.lane(5, 12, 20, 12)
	p.lane(13, 9, 13, 12)
	p.yard(2, 9, 17, 8)
	p.prop("bread-oven", 10, 10)
	p.prop("baker-stall", 14, 15)
	p.prop("woodpile", 7, 10)
	p.prop("hand-pump", 3, 10)
	p.prop("seat", 8, 15)
	p.prop("sack", 17, 10)
	p.prop("marigolds", 3, 13)
	return p.finish("bakehouse", F.FIELDSTONE, 0.0, true)

# A wheelwright mending a cart. Planks come in through the open yard;
# the replacement wheel stands by the tools on the other side.
static func wheelwright(seed_value: int) -> Dictionary:
	var p = Plan.new(24, 18, seed_value)
	p.room(1, 2, 9, 8, E, "joiner")
	p.room(14, 1, 8, 7, S, "cottage", F.TIMBER)
	p.lane(10, 6, 11, 6)
	p.lane(11, 6, 11, 17)
	p.lane(11, 10, 18, 10)
	p.lane(18, 8, 18, 10)
	p.yard(1, 10, 21, 7)
	p.fence(1, 11, 1, 16)
	p.fence(2, 16, 6, 16)
	p.prop("plane-bench", 5, 13)
	p.prop("planks", 3, 11)
	p.prop("wheel", 8, 12)
	p.prop("tool-pot", 7, 14)
	p.prop("cart", 16, 13)
	p.prop("broken-axle", 14, 15)
	p.prop("wood-shed", 20, 14)
	p.prop("hatchet", 18, 15)
	p.prop("post-bell", 12, 3)
	return p.finish("wheelwright", F.TIMBER, 0.0, true)

# A working kiln needs a firebreak. Raw jars sit inside the enclosure,
# finished pots go to market beside the gate.
static func potters_close(seed_value: int) -> Dictionary:
	var p = Plan.new(22, 19, seed_value)
	p.room(1, 1, 9, 8, S, "potter")
	p.room(1, 12, 9, 7, N, "house", F.LIMESTONE)
	p.lane(5, 9, 5, 11)
	p.lane(0, 10, 14, 10)
	p.lane(14, 6, 14, 10)
	p.yard(10, 2, 10, 15)
	p.fence(12, 1, 20, 1)
	p.fence(20, 2, 20, 8)
	p.prop("kiln", 17, 5)
	p.prop("jugs", 17, 8)
	p.prop("woodpile", 14, 3)
	p.prop("hand-pump", 11, 6)
	p.prop("potter-stall", 14, 14)
	p.prop("crate", 17, 14)
	p.prop("ewer", 12, 12)
	return p.finish("potters_close", F.TERRACOTTA, 0.0, true)

static func sail_loft(seed_value: int) -> Dictionary:
	var p = Plan.new(23, 17, seed_value)
	p.room(1, 1, 10, 8, S, "rigging", F.TIMBER)
	p.room(14, 3, 8, 6, S, "fish")
	p.lane(0, 10, 18, 10)
	p.lane(6, 9, 6, 10)
	p.lane(18, 9, 18, 10)
	p.lane(12, 10, 12, 16)
	p.yard(2, 9, 19, 7)
	p.prop("sails", 4, 14)
	p.prop("trestle", 8, 13)
	p.prop("basket", 9, 15)
	p.prop("casks", 16, 14)
	p.prop("net", 20, 13)
	p.prop("post-bell", 12, 7)
	return p.finish("sail_loft", F.DRIFTWOOD, 0.0, true)

# The watch hut has one heated bunk room and a chart desk under the
# lee wall. The snow fence leaves a gap aligned with the stair outside.
static func winter_station(seed_value: int) -> Dictionary:
	var p = Plan.new(23, 17, seed_value)
	p.room(2, 2, 10, 8, S, "lodge", F.TIMBER)
	p.room(11, 2, 8, 7, S, "charts")
	p.lane(7, 10, 7, 12)
	p.lane(7, 12, 15, 12)
	p.lane(15, 9, 15, 12)
	p.lane(11, 12, 11, 15)
	p.fence(1, 11, 1, 15)
	p.fence(2, 15, 8, 15)
	p.fence(14, 15, 21, 15)
	p.fence(21, 7, 21, 14)
	p.yard(1, 1, 20, 14)
	p.prop("wood-shed", 3, 12)
	p.prop("woodpile", 6, 14)
	p.prop("post-bell", 13, 10)
	p.prop("survey-tripod", 18, 12)
	p.prop("weather-vane", 21, 4)
	p.prop("crate", 16, 14)
	var plan = p.finish("winter_station", F.SLATE, 0.0)
	plan.outpost = true
	return plan
