extends RefCounted

# A regional trade, a place to stay and two other destinations anchor
# the high street. The remaining frontage can support smaller households.
const Plan = preload("res://core/generation/settlement_plan.gd")
const F = preload("res://core/world/settlement_art.gd").Finish
const SHOPS = {
	# Width, depth, frontage display and working stock.
	"inn": [11, 8, "casks", "post-bell"],
	"charts": [8, 7, "well", "guidepost"],
	"store": [8, 7, "stall", "crate"],
	"weaver": [9, 8, "cloth-stall", "linens"],
	"press": [10, 8, "fruit-stall", "basket"],
	"smith": [9, 8, "anvil", "tool-pot"],
	"bakery": [10, 8, "baker-stall", "sack"],
	"potter": [9, 7, "potter-stall", "jugs"],
	"joiner": [9, 8, "sawhorse", "planks"],
	"shrine": [9, 7, "votive-lamp", "marigolds"],
}
const DISTRICTS = {
	# Building stone, main trades, optional neighbours, household yards.
	"orchard_row": [F.DRIFTWOOD, ["weaver", "press"], ["store", "charts", "shrine"], ["taro", "dye", "fruit"]],
	"potters_gate": [F.TERRACOTTA, ["potter", "store"], ["weaver", "smith", "shrine"], ["clay", "dye", "fruit"]],
	"bread_market": [F.LIMESTONE, ["bakery", "charts"], ["press", "smith", "weaver"], ["garden", "timber", "fruit"]],
	"lantern_row": [F.SLATE, ["joiner", "smith"], ["store", "charts", "shrine"], ["timber", "laundry"]],
}

var rng = RandomNumberGenerator.new()
var p: Plan
var width: int
var street: int
var stone: int
var yards: Array

static func orchard_row(seed_value: int) -> Dictionary:
	return new()._build("orchard_row", seed_value)

static func potters_gate(seed_value: int) -> Dictionary:
	return new()._build("potters_gate", seed_value)

static func bread_market(seed_value: int) -> Dictionary:
	return new()._build("bread_market", seed_value)

static func lantern_row(seed_value: int) -> Dictionary:
	return new()._build("lantern_row", seed_value)

func _pick(options: Array):
	return options[rng.randi_range(0, options.size() - 1)]

func _build(id: String, seed_value: int) -> Dictionary:
	rng.seed = seed_value + 39901
	var district: Array = DISTRICTS[id]
	stone = district[0]
	yards = district[3].duplicate()
	var shops = district[1] + ["inn", _pick(district[2])]
	width = rng.randi_range(45, 56)
	street = rng.randi_range(23, 25)
	var south = rng.randi_range(23, 25)
	p = Plan.new(width, street + south + 1, seed_value)
	p.lane(0, street, width - 1, street)
	# Some crossroads line up. Others enter opposite ends of the market.
	var branch = rng.randi_range(16, width / 2 - 2)
	var stagger = rng.randf() < 0.76
	for dy in [-1, 1]:
		if dy > 0 and stagger: branch = width - 1 - rng.randi_range(16, width / 2 - 2)
		var reach = street if dy < 0 else south
		var through = false
		for dx in [-1, 1]:
			var role: String = shops.pop_at(rng.randi_range(0, shops.size() - 1))
			var parcel = branch if dx < 0 else width - 1 - branch
			var deep = parcel < 19 or role == "inn" or rng.randf() < 0.28
			_frontage(branch, dx, dy, role, deep)
			if not deep:
				_back_lane(branch, dx, dy, reach)
				through = true
		if through:
			p.lane(branch, street, branch, street + dy * reach)
		else:
			# The backs of two shops form a small court. End the lane at
			# a public fixture when there is no household beyond it.
			p.lane(branch, street, branch, street + dy * 6)
			p.prop("post-bell" if id == "lantern_row" else "hand-pump", branch, street + dy * 8)
			p.prop("stone-lantern", branch + dy, street + dy * 11)
			p.yard(branch - 2, street + (1 if dy > 0 else -12), 5, 12)
	return p.finish(id, stone, 0.0, true)

func _frontage(branch: int, dx: int, dy: int, role: String, deep: bool) -> void:
	var shop: Array = SHOPS[role]
	var edge := branch + dx * 3
	var span: int = shop[0]
	# Tall awnings need another cell on each side after a half turn.
	var setback: int
	match role:
		"bakery", "potter": setback = 7
		"charts", "shrine": setback = 6
		_: setback = rng.randi_range(5, 6)
	var door = _face_street(edge, dx, dy, span, shop[1], setback, role, stone)
	# Leave walking room around the trading counters. The two sides
	# follow their own shop doors, even when the crossroads are offset.
	p.lane(branch, street + dy, door.x + dx, street + dy)
	p.prop(shop[2], edge, street + dy * ((setback + 1) / 2))
	p.prop(shop[3], edge + dx * (span - 3), street + dy * 3)
	if deep:
		var rear_role = "lodge" if role == "inn" else ("grain" if role == "bakery" else _pick(["house", "store"]))
		_chamber(door, dy, shop[1], mini(8, span - 1), rear_role, stone)
	# A recessed counter and a projecting house sometimes share a gable.
	# Give the shopkeeper an independent front door in either case.
	var remaining = (width - 2 - edge if dx > 0 else edge - 1) + 1
	var shared = remaining < span + 9 or rng.randf() < 0.67
	var step = span - 1 if shared else span + 2
	edge += dx * step
	remaining -= step
	while remaining >= 7:
		var face = rng.randi_range(7, mini(remaining, 10))
		var recess = rng.randi_range(2, 4)
		var home = "cottage" if shared else _pick(["house", "lodge"])
		var depth = rng.randi_range(7, 8)
		var room = _face_street(edge, dx, dy, face, depth, recess, home, stone if shared else F.TIMBER)
		if deep and face >= 8 and rng.randf() < 0.48:
			_chamber(room, dy, depth, 7, _pick(["charts", "store", "house"]), stone if shared else F.TIMBER)
		if recess == 4:
			p.prop(_pick(["herb-pot", "stone-lantern", "ewer"]), edge + dx * (face - 2), street + dy * 2)
		step = face + rng.randi_range(1, 3)
		edge += dx * step
		remaining -= step
		shared = false

func _face_street(edge: int, dx: int, dy: int, span: int, depth: int, setback: int, role: String, material: int) -> Vector2i:
	var x = edge if dx > 0 else edge - span + 1
	var y = street + setback if dy > 0 else street - setback - depth + 1
	var door = p.room(x, y, span, depth, Vector2i(0, -dy), role, material)
	p.lane(door.x, door.y - dy, door.x, street)
	p.yard(x, street + (1 if dy > 0 else 1 - setback), span, setback - 1)
	return door

func _chamber(door: Vector2i, dy: int, depth: int, span: int, role: String, material: int) -> void:
	var wall = door.y + dy * (depth - 1)
	var size = rng.randi_range(7, 8)
	var y = wall if dy > 0 else wall - size + 1
	p.room(door.x - span / 2, y, span, size, Vector2i(0, -dy), role, material, true)

# The end houses face the side lanes. A yard docks against the back of
# a real house and only grows as far as the edge of the available plot.
func _back_lane(branch: int, dx: int, dy: int, reach: int) -> void:
	var span = rng.randi_range(7, 8)
	var depth = rng.randi_range(7, 8)
	var edge = branch + 3 * dx
	var x = edge if dx > 0 else edge - depth + 1
	var y = street + (reach - span if dy > 0 else 1 - reach)
	var door = p.room(x, y, depth, span, Vector2i(-dx, 0), _pick(["lodge", "house"]), F.TIMBER)
	p.lane(door.x - dx, door.y, branch, door.y)
	if yards.is_empty() or rng.randf() < 0.14: return
	var kind: String = yards.pop_at(rng.randi_range(0, yards.size() - 1))
	var back = edge + dx * depth
	var far = back + dx * 7
	var end = y if dy < 0 else y + span - 1
	var row = end - dy * 3
	p.yard(mini(back, far), y, 8, span)
	p.fence(back, end, far, end)
	p.fence(far, end, far, end - dy * (span - 1))
	match kind:
		"timber":
			p.prop("wood-shed", back + dx * 4, row)
			p.prop("chopping-block", back + dx, row - dy * 2)
		"laundry", "dye":
			p.prop("laundry" if kind == "laundry" else "dye-rail", back + dx * 4, row)
			p.prop("washtub" if kind == "laundry" else "indigo-vat", back + dx * 2, row - dy * 3)
		"clay":
			p.prop("kiln", back + dx * 4, row)
			p.prop("urns", back + dx * 2, row - dy * 3)
		_:
			var crop = "citrus" if kind == "fruit" else ("taro" if kind == "taro" else "radishes")
			for offset in [1, 3, 5]:
				p.prop(crop, back + dx * offset, row)
			p.prop("hand-pump", back + dx * 2, row - dy * 3)
