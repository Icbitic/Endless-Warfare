extends RefCounted

# A camp leaves a small clearing, never a road network or a room footprint.
const Plan = preload("res://core/generation/settlement_plan.gd")
const F = preload("res://core/world/settlement_art.gd").Finish

static func _camp(p, id: String) -> Dictionary:
	var plan = p.finish(id, F.DRIFTWOOD, 0.0)
	plan.outpost = true
	plan.camp = true
	return plan

# The lookout is a field camp, with canvas for the night and no masonry.
# No open fire under a tent and a clear view past the survey instrument.
static func chart_camp(seed_value: int) -> Dictionary:
	var p = Plan.new(16, 13, seed_value)
	p.yard(1, 2, 12, 8)
	p.yard(4, 8, 10, 4)
	var forward = seed_value & 4
	p.prop("trail-tent", 5, 5)
	p.prop("fire-ring", 7, 7)
	p.prop("chart-board", 10, 9)
	p.prop("survey-tripod", 12, 4 if forward else 11)
	if seed_value & 8:
		p.prop("woodpile", 5, 8)
		p.prop("parcel", 3, 7)
	else:
		p.prop("crate", 6, 10)
		p.prop("trail-map", 9, 4)
	if seed_value & 1: p.prop("stool", 8, 9)
	return _camp(p, "chart_camp")

static func signal_camp(seed_value: int) -> Dictionary:
	var p = Plan.new(19, 15, seed_value)
	p.yard(2, 2, 12, 9)
	p.yard(5, 7, 12, 6)
	p.prop("trail-tent", 5, 5)
	if seed_value & 2:
		p.prop("weather-vane", 13, 9)
		p.prop("flag", 8, 4)
	else:
		p.prop("storm-bell", 15, 5)
		p.prop("stone-lantern", 12, 9)
	p.prop("fire-ring", 8, 8)
	p.prop("seat", 9, 10)
	p.prop("woodpile", 6, 9)
	p.prop("signal", 12, 4)
	p.prop("barrel" if seed_value & 1 else "crate", 4, 8)
	return _camp(p, "signal_camp")

# A canvas field laboratory in the forest. Specimens are pressed at
# the table, then tied into parcels for the walk out to the coast.
static func field_press(seed_value: int) -> Dictionary:
	var p = Plan.new(15, 14, seed_value)
	p.yard(2, 2, 10, 7)
	p.yard(4, 6, 10, 6)
	p.prop("trail-tent", 4, 5)
	p.prop("basket", 3, 8)
	if seed_value & 4:
		p.prop("shelf", 9, 5)
		p.prop("herb-pot", 6, 2)
		p.prop("table", 9, 9)
		p.prop("stool", 11, 9)
		p.prop("parcel", 7, 10)
	else:
		p.prop("table", 9, 4)
		p.prop("stool", 7, 4)
		p.prop("sage", 7, 9)
		p.prop("barrow", 10, 10)
	p.prop("sage" if seed_value & 1 else "marigolds", 12, 6)
	return _camp(p, "field_press")

# A patch of freshly split timber, with the frame at the far end
# of the log and the fire safely across the clearing.
static func cutters_camp(seed_value: int) -> Dictionary:
	var p = Plan.new(16, 12, seed_value)
	p.yard(2, 4, 11, 6)
	p.yard(6, 1, 6, 4)
	p.prop("trail-tent", 4, 8)
	p.prop("cut-logs", 9, 3)
	p.prop("fire-ring", 4, 4)
	if seed_value & 2:
		p.prop("sawhorse", 11, 9)
		p.prop("planks", 7, 9)
		p.prop("tool-pot", 12, 6)
	else:
		p.prop("chopping-block", 8, 6)
		p.prop("woodpile", 12, 5)
	return _camp(p, "cutters_camp")

# A net has been hung up to dry and a line left coiled for the morning.
static func tide_camp(seed_value: int) -> Dictionary:
	var p = Plan.new(15, 12, seed_value)
	p.yard(1, 3, 9, 6)
	p.yard(7, 6, 7, 5)
	p.prop("trail-tent", 5, 5)
	p.prop("net", 11, 7)
	p.prop("coil", 9, 9)
	p.prop("fire-ring", 7, 8)
	if seed_value & 8:
		p.prop("basket", 12, 9)
		p.prop("casks", 3, 8)
	else:
		p.prop("sails", 10, 3)
		p.prop("tool-pot", 3, 8)
	return _camp(p, "tide_camp")

# A water stop beneath a palm roof. Keep an open side to approach the jug.
static func shade_camp(seed_value: int) -> Dictionary:
	var p = Plan.new(14, 12, seed_value)
	p.yard(2, 1, 7, 7)
	p.yard(5, 5, 7, 6)
	p.prop("thatch", 5, 4)
	p.prop("jugs", 3, 6)
	p.prop("fire-ring", 6, 9)
	if seed_value & 2:
		p.prop("seat", 8, 6)
		p.prop("basket", 10, 8)
	else:
		p.prop("cart", 10, 4)
		p.prop("broken-axle", 10, 7)
		p.prop("sack", 8, 9)
	return _camp(p, "shade_camp")

# A short trail ends at a votive stone. A pilgrim has pitched a tent
# clear of the offerings, leaving a path between the two.
static func pilgrim_camp(seed_value: int) -> Dictionary:
	var p = Plan.new(15, 13, seed_value)
	p.yard(2, 4, 8, 7)
	p.yard(8, 2, 5, 6)
	p.prop("stele", 10, 4)
	p.prop("votive-lamp", 12, 7)
	p.prop("trail-tent", 4, 6)
	p.prop("fire-ring", 6, 9)
	if seed_value & 1:
		p.prop("basket", 7, 5)
		p.prop("sign", 3, 10)
	else:
		p.prop("marigolds", 8, 4)
		p.prop("ewer", 8, 7)
	return _camp(p, "pilgrim_camp")

# A canvas shelter in the lee of a boulder. The cold fire and bundles
# are close together, leaving space for hauling supplies.
static func ice_camp(seed_value: int) -> Dictionary:
	var p = Plan.new(14, 11, seed_value)
	p.yard(2, 2, 8, 7)
	p.yard(8, 5, 5, 5)
	p.prop("rock-shelter", 4, 4)
	p.prop("trail-tent", 8, 5)
	p.prop("woodpile", 3, 7)
	p.prop("fire-ring", 6, 8)
	if seed_value & 4:
		p.prop("crate", 11, 8)
		p.prop("flag", 11, 4)
	else:
		p.prop("survey-tripod", 11, 7)
		p.prop("trail-map", 8, 9)
	return _camp(p, "ice_camp")
