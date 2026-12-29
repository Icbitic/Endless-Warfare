class_name RuinRoofStructure
extends RefCounted

# Optional offline gravity diagnostic. Artistic roof generation does not call
# this solver, and its results never remove or constrain generated roof cells.
# Structural calibration: one cell = one metre. These dimensions match the
# native profiles: 2 px wide / 3 px deep roof beams seated in wall pockets, with
# a .5 px deck above them. Weathering reduces E and strength, not geometry.
const CELL_METRES = WorldTypes.CELL_METRES
const SPACING = 2
const WIDTH = 2.0*CELL_METRES/8.0
const DEPTH = 3.0*CELL_METRES/8.0
const DECK_DEPTH = .5*CELL_METRES/8.0
const DENSITY = 500.0
const GRAVITY = 9.81
const MODULUS = 8e9
const BENDING_STRENGTH = 8e6
const SHEAR_STRENGTH = 1e6
const ROOF_WEIGHT = DENSITY*DECK_DEPTH*GRAVITY+180.0
const INERTIA = WIDTH*DEPTH*DEPTH*DEPTH/12.0
const SECTION = WIDTH*DEPTH*DEPTH/6.0
const DEFLECTION_RATIO = 150.0
const AXES = [Vector2i.RIGHT,Vector2i.DOWN]

static func calculate(footprint: Dictionary,walls: Dictionary,excluded: Dictionary,seed_value: int) -> Dictionary:
	var started = Time.get_ticks_usec()
	var members: Array[Dictionary] = []
	var deck: Dictionary[Vector2i,bool] = {}
	var rot = FastNoiseLite.new()
	rot.seed = seed_value
	rot.frequency = 1.0/7.0
	rot.fractal_octaves = 2
	# Weathering affects covering and its timber together for this diagnostic.
	var usable: Dictionary[Vector2i,bool] = {}
	var covering_condition: Dictionary[Vector2i,float] = {}
	for pos: Vector2i in footprint:
		if not excluded.has(pos):
			usable[pos] = true
			var weathering = rot.get_noise_2d(pos.x,pos.y)
			covering_condition[pos] = lerpf(.12,1.0,clampf(.5+weathering*1.8,0.0,1.0))
			if weathering > -.035: deck[pos] = true
	for axis: Vector2i in AXES:
		var across = Vector2i(-axis.y,axis.x)
		for start: Vector2i in usable:
			if usable.has(start-axis) or posmod(start.x*across.x+start.y*across.y+seed_value,SPACING) != 0: continue
			var cells: Array[Vector2i] = []
			var pos = start
			while usable.has(pos):
				cells.append(pos)
				pos += axis
			if cells.size() < 3: continue
			var supports = PackedInt32Array()
			for index in range(cells.size()):
				if walls.has(cells[index]): supports.append(index)
			if supports.size() < 2: continue
			# Joists end at their room's bearing walls. They are not one continuous
			# timber passing through every room: damage in a wide nave must not
			# erase the separately supported roof of an adjacent small room.
			for bearing in range(supports.size()-1):
				var span: Array[Vector2i] = cells.slice(supports[bearing],supports[bearing+1]+1)
				var active = PackedByteArray()
				active.resize(span.size()-1)
				active.fill(1)
				var condition = PackedFloat64Array()
				for index in range(active.size()):
					var point = Vector2(span[index])+Vector2(axis)*.5
					condition.append(lerpf(.12,1.0,clampf(.5+rot.get_noise_2d(point.x,point.y)*1.8,0.0,1.0)))
				members.append({"cells":span,"axis":axis,"active":active,"condition":condition,"responses":[]})
	var covering_capacity = {"spans":{},"max_sag_m":0.0}
	_remove_small_sheets(deck)
	var initial_edges = 0
	for member in members: initial_edges += member.active.size()
	var passes = 0
	var max_error = 0.0
	while passes <= initial_edges+1:
		passes += 1
		# Trim unsupported ends and disconnected pieces before calculating loads.
		for member in members: _bearing_runs(member,walls,true)
		var nodes = _nodes(members)
		var loads: Array[PackedFloat64Array] = []
		for member in members:
			var load = PackedFloat64Array()
			load.resize(member.cells.size())
			loads.append(load)
		for pos: Vector2i in deck.keys():
			var targets = _deck_supports(pos,deck,nodes,walls,covering_condition,covering_capacity)
			if targets.is_empty():
				deck.erase(pos)
				continue
			for target: Vector3 in targets:
				if target.x >= 0: loads[int(target.x)][int(target.y)] += ROOF_WEIGHT*CELL_METRES*CELL_METRES*target.z
		var removed = 0
		for member_index in range(members.size()):
			var member = members[member_index]
			member.responses = []
			for run: Vector2i in _bearing_runs(member,walls,false):
				var lengths = PackedFloat64Array()
				var rigidity = PackedFloat64Array()
				var weight = PackedFloat64Array()
				var supports = PackedInt32Array()
				for index in range(run.x,run.y):
					lengths.append(CELL_METRES)
					rigidity.append(MODULUS*INERTIA*member.condition[index])
					weight.append(DENSITY*WIDTH*DEPTH*GRAVITY)
				for index in range(run.x,run.y+1):
					if walls.has(member.cells[index]): supports.append(index-run.x)
				var response = BeamStatics.solve(lengths,rigidity,weight,supports,loads[member_index].slice(run.x,run.y+1))
				var invalid = not response.stable
				if response.stable:
					max_error = maxf(max_error,response.force_error)
					# An unanchored bearing cannot pull down on a lifting joist.
					invalid = Array(response.reactions).min() < -1e-5*maxf(1.0,response.load)
				if invalid:
					for index in range(run.x,run.y): member.active[index] = 0
					removed += run.y-run.x
					continue
				var worst = 0
				var utilization = 0.0
				for index in range(lengths.size()):
					var condition: float = member.condition[run.x+index]
					var stress: float = response.moments[index]/(SECTION*BENDING_STRENGTH*condition)
					stress = maxf(stress,1.5*response.shear[index]/(WIDTH*DEPTH*SHEAR_STRENGTH*condition))
					if stress > utilization:
						utilization = stress
						worst = index
				var span = 0
				for index in range(supports.size()-1): span = maxi(span,supports[index+1]-supports[index])
				var sag_ratio: float = response.max_sag*DEFLECTION_RATIO/maxf(CELL_METRES,span*CELL_METRES)
				if utilization > 1.0 or sag_ratio > 1.0:
					member.active[run.x+worst] = 0
					removed += 1
				else:
					member.responses.append({"range":run,"max_sag_m":response.max_sag,"utilization":utilization,"sag_ratio":sag_ratio,"load_n":response.load,"reactions_n":response.reactions})
		if removed == 0: break
	var beams: Dictionary[Vector2i,int] = {}
	var remaining = 0
	var max_sag = 0.0
	var max_utilization = 0.0
	for member in members:
		for response in member.responses:
			max_sag = maxf(max_sag,response.max_sag_m)
			max_utilization = maxf(max_utilization,response.utilization)
		var bit = 1 if member.axis == Vector2i.RIGHT else 2
		for index in range(member.active.size()):
			if member.active[index] == 0: continue
			remaining += 1
			for point: Vector2i in [member.cells[index],member.cells[index+1]]: beams[point] = beams.get(point,0)|bit
	# Keep bearing caps only where a standing frame or sheet actually uses them.
	for pos: Vector2i in beams:
		if walls.has(pos): deck[pos] = true
	return {"deck":deck,"beams":beams,"members":members,"beam_count":members.size(),"failed_members":initial_edges-remaining,
		"passes":passes,"max_sag_m":max_sag,"max_utilization":max_utilization,"equilibrium_error_n":max_error,
		"deck_sag_m":covering_capacity.max_sag_m,"solve_ms":(Time.get_ticks_usec()-started)/1000.0}

static func _bearing_runs(member: Dictionary,walls: Dictionary,trim: bool) -> Array[Vector2i]:
	var runs: Array[Vector2i] = []
	var index = 0
	while index < member.active.size():
		if member.active[index] == 0:
			index += 1
			continue
		var begin = index
		while index < member.active.size() and member.active[index] != 0: index += 1
		var end = index
		var first = -1
		var last = -1
		for node in range(begin,end+1):
			if walls.has(member.cells[node]):
				if first < 0: first = node
				last = node
		if trim:
			for edge in range(begin,end):
				if first == last or edge < first or edge >= last: member.active[edge] = 0
		if first >= 0 and last > first: runs.append(Vector2i(first,last))
	return runs

static func _nodes(members: Array[Dictionary]) -> Array[Dictionary]:
	var result: Array[Dictionary] = [{},{}]
	for member_index in range(members.size()):
		var member = members[member_index]
		var slot = 0 if member.axis == Vector2i.RIGHT else 1
		for index in range(member.active.size()):
			if member.active[index] == 0: continue
			result[slot][member.cells[index]] = Vector2i(member_index,index)
			result[slot][member.cells[index+1]] = Vector2i(member_index,index+1)
	return result

static func _deck_supports(pos: Vector2i,deck: Dictionary,nodes: Array[Dictionary],walls: Dictionary,condition: Dictionary,capacity: Dictionary) -> Array[Vector3]:
	if walls.has(pos): return [Vector3(-1,0,1)]
	var direct: Array[Vector3] = []
	for family in nodes:
		if family.has(pos): direct.append(Vector3(family[pos].x,family[pos].y,1))
	if not direct.is_empty():
		for index in range(direct.size()): direct[index].z /= direct.size()
		return direct
	for slot in range(2):
		var across = Vector2i.DOWN if slot == 0 else Vector2i.RIGHT
		var bearings: Array[Vector2i] = []
		var distances = PackedInt32Array()
		var weakest: float = condition[pos]
		for sign_value in [-1,1]:
			var distance = 1
			var point: Vector2i = pos+across*sign_value
			# Intact boards can bridge a missing joist. Search actual bearings
			# through the sheet, then let bending/sag decide the possible span.
			while deck.has(point):
				weakest = minf(weakest,condition[point])
				if nodes[slot].has(point) or walls.has(point):
					bearings.append(nodes[slot].get(point,Vector2i(-1,0)))
					distances.append(distance)
					break
				distance += 1
				point += across*sign_value
		if bearings.size() != 2: continue
		var span = distances[0]+distances[1]
		if not capacity.spans.has(span): capacity.spans[span] = _covering_capacity(span)
		var check: Dictionary = capacity.spans[span]
		if check.utilization > weakest: continue
		capacity.max_sag_m = maxf(capacity.max_sag_m,check.sag_m/weakest)
		return [Vector3(bearings[0].x,bearings[0].y,float(distances[1])/span),Vector3(bearings[1].x,bearings[1].y,float(distances[0])/span)]
	return []

static func _covering_capacity(cells: int) -> Dictionary:
	var length = cells*CELL_METRES
	var rigidity = MODULUS*CELL_METRES*pow(DECK_DEPTH,3)/12.0
	var response = BeamStatics.solve(PackedFloat64Array([CELL_METRES*.5,length,CELL_METRES*.5]),PackedFloat64Array([rigidity,rigidity,rigidity]),
		PackedFloat64Array([ROOF_WEIGHT*CELL_METRES,ROOF_WEIGHT*CELL_METRES,ROOF_WEIGHT*CELL_METRES]),PackedInt32Array([1,2]))
	if not response.stable: return {"utilization":INF,"sag_m":INF}
	var bending: float = Array(response.moments).max()/(CELL_METRES*DECK_DEPTH*DECK_DEPTH/6.0*BENDING_STRENGTH)
	var shear: float = 1.5*Array(response.shear).max()/(CELL_METRES*DECK_DEPTH*SHEAR_STRENGTH)
	return {"utilization":maxf(maxf(bending,shear),response.max_sag*DEFLECTION_RATIO/length),"sag_m":response.max_sag}

static func _remove_small_sheets(deck: Dictionary) -> void:
	var visited: Dictionary[Vector2i,bool] = {}
	for start: Vector2i in deck.keys():
		if visited.has(start): continue
		var group: Array[Vector2i] = [start]
		visited[start] = true
		var head = 0
		while head < group.size():
			var pos = group[head]
			head += 1
			for direction: Vector2i in [Vector2i.UP,Vector2i.DOWN,Vector2i.LEFT,Vector2i.RIGHT]:
				var next = pos+direction
				if deck.has(next) and not visited.has(next):
					visited[next] = true
					group.append(next)
		if group.size() < 3:
			for pos: Vector2i in group: deck.erase(pos)
