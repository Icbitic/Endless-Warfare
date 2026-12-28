extends RefCounted

# These blocks need a town. Their public streets meet neighbouring lanes,
# while household greens, drying yards and loading bays face away from traffic.
const Plan = preload("res://core/generation/settlement_plan.gd")
const F = preload("res://core/world/settlement_art.gd").Finish
const N = Vector2i.UP
const E = Vector2i.RIGHT
const S = Vector2i.DOWN
const W = Vector2i.LEFT

# Cottages on the uphill side share a party wall. The family houses opposite
# open on a green with water, laundry and a bench out of the main thoroughfare.
static func well_close(seed_value: int) -> Dictionary:
	var p = Plan.new(34, 27, seed_value)
	p.room(1, 2, 8, 7, S, "cottage")
	p.room(8, 2, 8, 7, S, "lodge")
	p.room(23, 3, 10, 7, S, "house", F.FIELDSTONE)
	p.room(2, 18, 9, 7, N, "house")
	p.room(12, 18, 7, 7, N, "house")
	p.room(24, 17, 8, 8, W, "house", F.FIELDSTONE)
	p.lane(0, 12, 33, 12)
	p.lane(20, 0, 20, 26)
	p.lane(5, 9, 5, 12)
	p.lane(12, 9, 12, 12)
	p.lane(28, 10, 28, 12)
	p.lane(6, 12, 6, 17)
	p.lane(15, 12, 15, 17)
	p.lane(20, 21, 23, 21)
	p.yard(2, 9, 14, 8)
	p.yard(18, 13, 11, 10)
	p.prop("well", 11, 15)
	p.prop("pail", 8, 15)
	p.prop("laundry", 3, 15)
	p.prop("herb-pot", 14, 10)
	p.prop("marigolds", 3, 10)
	p.prop("bench", 17, 15)
	p.prop("barrel", 22, 7)
	p.prop("washtub", 22, 4)
	p.prop("woodpile", 22, 24)
	p.prop("kitchen-herbs", 27, 15)
	p.prop("daisies", 30, 15)
	return p.finish("well_close", F.TIMBER, 0.0, true)

# The guest house opens onto a crossroads. A clerk keeps the day's accounts
# beside the market. Carts unload at the rear wall of the store.
static func exchange_square(seed_value: int) -> Dictionary:
	var p = Plan.new(36, 29, seed_value)
	p.room(1, 1, 12, 8, S, "inn", F.TIMBER)
	p.room(15, 2, 7, 7, S, "charts")
	p.room(27, 1, 8, 9, W, "store")
	p.room(2, 20, 9, 8, N, "weaver", F.TIMBER)
	p.room(24, 21, 10, 7, N, "house", F.TIMBER)
	p.lane(0, 14, 35, 14)
	p.lane(24, 0, 24, 14)
	p.lane(24, 5, 26, 5)
	p.lane(7, 9, 7, 14)
	p.lane(18, 9, 18, 14)
	p.lane(6, 14, 6, 19)
	p.lane(14, 14, 14, 28)
	p.lane(29, 14, 29, 20)
	p.yard(3, 9, 29, 10)
	p.yard(14, 17, 10, 9)
	p.prop("supper", 4, 11)
	p.prop("seat", 1, 11)
	p.prop("sign", 9, 11)
	p.prop("chart-board", 20, 11)
	p.prop("parcel", 16, 11)
	p.prop("cart", 32, 12)
	p.prop("crate", 29, 12)
	p.prop("cloth-stall", 10, 17)
	p.prop("linens", 3, 17)
	p.prop("spinning-wheel", 12, 22)
	p.prop("fruit-stall", 19, 17)
	p.prop("potter-stall", 24, 17)
	p.prop("jugs", 27, 19)
	p.prop("bench", 17, 24)
	p.prop("post-bell", 21, 24)
	p.prop("marigolds", 32, 18)
	return p.finish("exchange_square", F.LIMESTONE, 0.0, true)

# A shared service court between a forge and joiner. Timber dries at the
# far end, away from the anvil. The foreman's cottage has its own short lane.
static func guild_yard(seed_value: int) -> Dictionary:
	var p = Plan.new(30, 25, seed_value)
	p.room(2, 2, 10, 8, S, "smith", F.FIELDSTONE)
	p.room(18, 1, 10, 8, S, "joiner")
	p.room(21, 16, 8, 8, W, "cottage")
	p.lane(0, 13, 29, 13)
	p.lane(7, 10, 7, 13)
	p.lane(23, 9, 23, 13)
	p.lane(16, 13, 16, 24)
	p.lane(16, 20, 20, 20)
	p.yard(1, 10, 25, 11)
	p.fence(1, 16, 1, 22)
	p.fence(2, 22, 12, 22)
	p.prop("anvil", 4, 17)
	p.prop("barrel", 4, 20)
	p.prop("wheel", 10, 11)
	p.prop("broken-axle", 9, 17)
	p.prop("sawhorse", 12, 19)
	p.prop("plane-bench", 19, 11)
	p.prop("planks", 26, 11)
	p.prop("trestle", 18, 16)
	p.prop("woodpile", 18, 23)
	p.prop("hand-pump", 14, 5)
	p.prop("pail", 14, 7)
	return p.finish("guild_yard", F.TIMBER, 0.0, true)
