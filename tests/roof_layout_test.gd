extends SceneTree
var failures = 0

func _initialize() -> void: call_deferred("run")
func check(value: bool,message: String) -> void:
	if not value:
		failures += 1
		push_error("ROOF_LAYOUT: "+message)

func run() -> void:
	var footprint: Dictionary[Vector2i,bool] = {}
	var partitions: Dictionary[Vector2i,bool] = {}
	for y in range(11):
		for x in range(25):
			var p = Vector2i(x,y)
			footprint[p] = true
			if y in [0,10] or x in [0,8,16,24]: partitions[p] = true
	var excluded = {Vector2i(3,3):true}
	var saved = footprint.duplicate()
	var layout = RuinRoofLayout.compose(footprint,partitions,partitions,excluded,99)
	check(layout.rooms == 3 and layout.covered_rooms == 1 and layout.open_rooms == 1 and layout.edge_rooms == 1,"neighbouring rooms have a clear covered/open/eave contrast")
	for state: Dictionary in layout.states:
		match state.mode:
			RuinRoofLayout.Mode.COVERED:
				check(state.covered > state.cells*.55 and state.covered < state.cells,"covered rooms retain a broad roof with a collapsed opening")
			RuinRoofLayout.Mode.OPEN:
				check(state.covered == 0,"an open room has no interior covering")
			RuinRoofLayout.Mode.EDGE:
				check(state.covered > 0 and state.covered < state.cells*.5,"an edge-only room has a short eave rather than a full grid")
	check(layout.deck.keys().all(func(p): return footprint.has(p) and not excluded.has(p)),"roof composition respects the building footprint and plant openings")
	check(footprint == saved,"layout leaves the original room plan intact")
	var again = RuinRoofLayout.compose(footprint,partitions,partitions,excluded,99)
	check(layout == again,"composition is deterministic")
	var unconstrained = RuinRoofLayout.compose(footprint,partitions,{},excluded,99)
	check(unconstrained.states[0].covered == layout.states[0].covered,"missing supports do not physically reject the artistically generated roof")
	var large: Dictionary[Vector2i,bool] = {}
	var perimeter: Dictionary[Vector2i,bool] = {}
	for y in range(28):
		for x in range(32):
			var p = Vector2i(x,y)
			large[p] = true
			if x in [0,31] or y in [0,27]: perimeter[p] = true
	var open_span = RuinRoofLayout.compose(large,perimeter,{}, {},99)
	check(open_span.deck.size() > 500,"even a broad room can be roofed; gravity diagnostics never select its cells")
	print("ROOF_LAYOUT_RESULT: ","PASS" if failures == 0 else "FAIL","; rooms=",layout.rooms,"; panels=",layout.deck.size())
	quit(int(failures>0))
