class_name RuinRoofLayout
extends RefCounted

# Art-directed ceiling remnants follow the original rooms, not a strength
# solver. Whole shaded rooms alternate with open rooms and short eave pieces.
enum Mode { COVERED, OPEN, EDGE }

static func compose(footprint: Dictionary, partitions: Dictionary, walls: Dictionary, excluded: Dictionary, seed_value: int, village: bool = false) -> Dictionary:
	var interior: Dictionary[Vector2i,bool] = {}
	for pos: Vector2i in footprint:
		if not partitions.has(pos): interior[pos] = true
	var rooms = _groups(interior)
	rooms.sort_custom(func(a: Array,b: Array):
		if a.size() != b.size(): return a.size() > b.size()
		var pa: Vector2i = a[0]
		var pb: Vector2i = b[0]
		return pa.y < pb.y or (pa.y == pb.y and pa.x < pb.x))
	var deck: Dictionary[Vector2i,bool] = {}
	var states: Array[Dictionary] = []
	var noise = FastNoiseLite.new()
	noise.seed = seed_value
	noise.frequency = .19
	noise.fractal_octaves = 1
	var result = {"rooms":rooms.size(),"covered_rooms":0,"open_rooms":0,"edge_rooms":0,"collapsed_cells":0}
	for index in range(rooms.size()):
		var room: Array = rooms[index]
		var bounds = _bounds(room)
		var key = WorldTypes.coordinate_hash(bounds.position.x,bounds.position.y,seed_value)
		var mode = Mode.COVERED if key%10 < 6 else (Mode.EDGE if key%10 < 8 else Mode.OPEN)
		# Give a multi-room ruin a clear contrast of sheltered and open spaces.
		if village or index == 0: mode = Mode.COVERED
		elif index == 1: mode = Mode.OPEN
		elif index == 2: mode = Mode.EDGE
		result[["covered_rooms","open_rooms","edge_rooms"][mode]] += 1
		var holes = _openings(bounds,key) if not village and mode == Mode.COVERED and room.size() >= 18 else []
		var side = _eave_side(room,walls,key)
		var placed = 0
		for pos: Vector2i in room:
			if excluded.has(pos) or mode == Mode.OPEN: continue
			var retain = mode == Mode.COVERED
			if retain:
				for hole: Rect2 in holes:
					var q = (Vector2(pos)+Vector2.ONE*.5-hole.get_center())/(hole.size*.5)
					if q.length_squared() < 1.0+noise.get_noise_2d(pos.x,pos.y)*.18:
						retain = false
						break
			else:
				retain = _eave(pos,bounds,side,key,noise)
			if retain:
				deck[pos] = true
				placed += 1
		if mode == Mode.COVERED: result.collapsed_cells += room.size()-placed
		states.append({"bounds":bounds,"mode":mode,"cells":room.size(),"covered":placed})
	# Carry surviving sheets onto the original wall/door line. This joins their
	# shadows to the masonry without reconstructing beams across every opening.
	for pos: Vector2i in deck.keys():
		for direction: Vector2i in TerrainGenerationContext.NEIGHBORS:
			var edge = pos+direction
			if partitions.has(edge) and not excluded.has(edge): deck[edge] = true
	for group: Array in _groups(deck):
		if group.size() < 3:
			for pos: Vector2i in group: deck.erase(pos)
	result.deck = deck
	result.states = states
	return result

static func _openings(bounds: Rect2i,key: int) -> Array[Rect2]:
	var holes: Array[Rect2] = []
	var size = Vector2(bounds.size)
	var center = Vector2(bounds.position)+size*Vector2(.38+float((key>>4)%23)/100.0,.37+float((key>>10)%25)/100.0)
	var extent = Vector2(maxf(2.2,size.x*.38),maxf(2.2,size.y*.40))
	# One broad irregular collapse admits a readable pool of light. Large rooms
	# can have a smaller edge notch, instead of scattered single-cell pinholes.
	holes.append(Rect2(center-extent*.5,extent))
	if bounds.get_area() >= 110:
		var notch = Vector2(bounds.position)+size*Vector2(1.0 if key&1 else 0.0,.30+float((key>>15)%31)/100.0)
		var notch_size = Vector2(maxf(3.0,size.x*.32),maxf(3.0,size.y*.29))
		holes.append(Rect2(notch-notch_size*.5,notch_size))
	return holes

static func _eave_side(room: Array,walls: Dictionary,key: int) -> int:
	var scores = PackedInt32Array([0,0,0,0])
	for pos: Vector2i in room:
		for side in range(4):
			scores[side] += int(walls.has(pos+TerrainGenerationContext.NEIGHBORS[side]))
	var best = key%4
	for side in range(4):
		if scores[side] > scores[best]: best = side
	return best

static func _eave(pos: Vector2i,bounds: Rect2i,side: int,key: int,noise: FastNoiseLite) -> bool:
	var p = Vector2(pos-bounds.position)+Vector2.ONE*.5
	var size = Vector2(bounds.size)
	var depth = p.x if side == 0 else (size.x-p.x if side == 1 else (p.y if side == 2 else size.y-p.y))
	var along = p.y/size.y if side < 2 else p.x/size.x
	var taper = clampf(minf(along+.05,.90-along)*5.0,0.0,1.0)
	return depth < (1.5+float((key>>8)%3)*.45+noise.get_noise_2d(pos.x,pos.y)*.35)*taper

static func _bounds(cells: Array) -> Rect2i:
	var first: Vector2i = cells[0]
	var last = first
	for pos: Vector2i in cells:
		first = first.min(pos)
		last = last.max(pos)
	return Rect2i(first,last-first+Vector2i.ONE)

static func _groups(cells: Dictionary) -> Array[Array]:
	var result: Array[Array] = []
	var visited: Dictionary[Vector2i,bool] = {}
	var starts = cells.keys()
	starts.sort_custom(func(a: Vector2i,b: Vector2i): return a.y < b.y or (a.y == b.y and a.x < b.x))
	for start: Vector2i in starts:
		if visited.has(start): continue
		var group: Array[Vector2i] = [start]
		visited[start] = true
		var head = 0
		while head < group.size():
			var pos = group[head]
			head += 1
			for direction: Vector2i in TerrainGenerationContext.NEIGHBORS:
				var next = pos+direction
				if cells.has(next) and not visited.has(next):
					visited[next] = true
					group.append(next)
		result.append(group)
	return result
