extends SceneTree
var failures = 0

func _initialize() -> void:
	var footprint: Dictionary[Vector2i,bool] = {}
	var walls: Dictionary[Vector2i,bool] = {}
	for y in range(7):
		for x in range(7):
			footprint[Vector2i(x,y)] = true
			if x in [0,6] or y in [0,6]: walls[Vector2i(x,y)] = true
	var before = footprint.duplicate()
	var roof = RuinRoofStructure.calculate(footprint,walls,{},0)
	check(not roof.beams.is_empty() and not roof.deck.is_empty(),"short bearing-supported bays remain standing")
	check(roof.max_utilization <= 1.0 and roof.equilibrium_error_n < 1e-5,"every surviving span meets strength and force equilibrium")
	check(footprint == before,"the physical solver never edits building footprints")
	var repeated = RuinRoofStructure.calculate(footprint,walls,{},0)
	check(roof.deck == repeated.deck and roof.beams == repeated.beams,"settled geometry is deterministic")
	var none = RuinRoofStructure.calculate(footprint,{}, {},0)
	check(none.deck.is_empty() and none.beams.is_empty(),"removing all bearings collapses the entire roof")
	var row: Dictionary[Vector2i,bool] = {}
	for x in range(13): row[Vector2i(x,0)] = true
	var long_span = RuinRoofStructure.calculate(row,{Vector2i(0,0):true,Vector2i(12,0):true},{},0)
	var bearing = RuinRoofStructure.calculate(row,{Vector2i(0,0):true,Vector2i(6,0):true,Vector2i(12,0):true},{},0)
	check(long_span.failed_members > 0,"an overlong weathered joist fails under actual gravity load")
	check(bearing.beams.size() > long_span.beams.size(),"an intermediate load-bearing wall preserves more of the same frame")
	var neighbouring: Dictionary[Vector2i,bool] = {}
	for x in range(25): neighbouring[Vector2i(x,0)] = true
	var rooms = RuinRoofStructure.calculate(neighbouring,{Vector2i(0,0):true,Vector2i(6,0):true,Vector2i(24,0):true},{},0)
	check(rooms.beams.keys().any(func(pos): return pos.x > 0 and pos.x < 6),"a failed long neighbouring hall does not erase a separately supported small-room roof")
	var boards: Dictionary[Vector2i,bool] = {}
	var conditions: Dictionary[Vector2i,float] = {}
	for y in range(-4,5):
		boards[Vector2i(0,y)] = true
		conditions[Vector2i(0,y)] = 1.0
	var nodes: Array[Dictionary] = [{Vector2i(0,-2):Vector2i(0,0),Vector2i(0,2):Vector2i(1,0)},{}]
	var capacity = {"spans":{},"max_sag_m":0.0}
	var bridge = RuinRoofStructure._deck_supports(Vector2i.ZERO,boards,nodes,{},conditions,capacity)
	check(bridge.size() == 2,"intact boards bridge one missing joist when their bending and sag permit")
	boards.erase(Vector2i(0,1))
	check(RuinRoofStructure._deck_supports(Vector2i.ZERO,boards,nodes,{},conditions,capacity).is_empty(),"a broken board cannot bridge an actual hole")
	boards[Vector2i(0,1)] = true
	nodes[0] = {Vector2i(0,-4):Vector2i(0,0),Vector2i(0,4):Vector2i(1,0)}
	check(RuinRoofStructure._deck_supports(Vector2i.ZERO,boards,nodes,{},conditions,capacity).is_empty(),"overlong deck spans are rejected by the same physical calculation")
	var one_wall = RuinRoofStructure.calculate(row,{Vector2i(0,0):true},{},0)
	check(one_wall.beams.is_empty() and one_wall.deck.keys().all(func(pos): return pos == Vector2i.ZERO),"one pinned bearing cannot hold a roof as a cantilever")
	var grown_tree = {Vector2i(3,3):true}
	var pierced = RuinRoofStructure.calculate(footprint,walls,grown_tree,0)
	check(not pierced.deck.has(Vector2i(3,3)) and not pierced.beams.has(Vector2i(3,3)),"a tree growing through the ruins interrupts the roof frame")
	for member: Dictionary in roof.members:
		for response: Dictionary in member.responses:
			check(response.sag_ratio <= 1.0 and Array(response.reactions_n).min() >= -1e-5,"surviving joists have tolerable sag and compressive bearings")
	print("ROOF_STRUCTURE_RESULT: ","PASS" if failures == 0 else "FAIL","; short_beams=",roof.beams.size(),"; long=",long_span.beams.size(),"; intermediate=",bearing.beams.size(),"; solve_ms=",roof.solve_ms)
	quit(int(failures > 0))

func check(value: bool,message: String) -> void:
	if not value:
		failures += 1
		push_error("ROOF_STRUCTURE: "+message)
