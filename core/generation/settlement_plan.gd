extends RefCounted

# A plan is drawn in metres with its waterfront to the south. Rotate the
# finished footprint once, including gates, work yards and furniture.
const Art = preload("res://core/world/settlement_art.gd")
const Furnishings = preload("res://core/generation/room_furnishings.gd")

var rows: Array[String]
var buildings: Array[Dictionary] = []
var yards: Array[Rect2i] = []
var fixtures: Dictionary[Vector2i, String] = {}
var _seed: int
var _size: Vector2i

func _init(width: int, height: int, seed_value: int):
	_size = Vector2i(width, height)
	rows = RuinBlueprints._canvas(_size)
	_seed = seed_value

func room(x: int, y: int, width: int, height: int, face: Vector2i, role: String, finish: int = 0, interior: bool = false) -> Vector2i:
	var bounds = Rect2i(x, y, width, height)
	assert(width >= 5 and height >= 5 and Rect2i(Vector2i.ZERO, _size).encloses(bounds))
	var door = bounds.get_center()
	if face.x: door.x = x if face.x < 0 else x + width - 1
	if face.y: door.y = y if face.y < 0 else y + height - 1
	# A back room opens through its parent's far wall. Both central
	# aisles remain clear all the way to the street, including furniture.
	var linked = false
	for other in buildings:
		var neighbour: Rect2i = other.bounds
		if not bounds.intersects(neighbour): continue
		assert(not bounds.grow(-1).intersects(neighbour) and not neighbour.grow(-1).intersects(bounds), "Overlapping interiors")
		assert(not bounds.has_point(other.door), "Obstructed shared wall")
		if neighbour.has_point(door):
			assert(interior and neighbour.grow(-1).has_point(door + face))
			assert((other.door - door).sign() == face, "Misaligned inner door")
			linked = true
	assert(linked == interior, "Missing connecting wall")
	RuinBlueprints._room(rows, bounds)
	RuinBlueprints._put(rows, door, "+")
	var key = WorldTypes.coordinate_hash(x, y, _seed + 7081)
	buildings.append({"bounds": bounds, "door": door, "role": role, "finish": finish, "key": key})
	if interior: buildings.back().interior = true
	return door

func yard(x: int, y: int, width: int, height: int) -> void:
	var bounds = Rect2i(x, y, width, height)
	assert(Rect2i(Vector2i.ZERO, _size).encloses(bounds))
	yards.append(bounds)

func prop(kind: String, x: int, y: int) -> void:
	var at = Vector2i(x, y)
	assert(Art.FIXTURES.has(kind) and Rect2i(Vector2i.ZERO, _size).has_point(at))
	assert(rows[y][x] in [" ", "."] and not fixtures.has(at), "Occupied fixture site %s %s" % [kind, at])
	fixtures[at] = kind

func line(x: int, y: int, end_x: int, end_y: int, mark: String) -> void:
	assert(x == end_x or y == end_y)
	RuinBlueprints._line(rows, Vector2i(x, y), Vector2i(end_x, end_y), mark)

func lane(x: int, y: int, end_x: int, end_y: int) -> void:
	line(x, y, end_x, end_y, ":")

func fence(x: int, y: int, end_x: int, end_y: int) -> void:
	line(x, y, end_x, end_y, "=")

func finish(id: String, material: int, age: float, village: bool = false) -> Dictionary:
	for cell in fixtures:
		assert(rows[cell.y][cell.x] in [" ", "."], "Obstructed %s fitting at %s" % [id, cell])
	for building in buildings:
		assert(rows[building.door.y][building.door.x] == "+", "Missing %s entrance" % id)
	return {"id": id, "rows": rows, "buildings": buildings, "yards": yards, "fixtures": fixtures,
		"finish": material, "village": village, "wall_decay": [age * 0.70, age * 1.30],
		"floor_loss": age * 0.60}

# A fixture is part of a particular place, never a random decoration on
# every floor of that type. Lost paving takes its furniture with it.
static func dress(plan: Dictionary, damage: Dictionary, seed_value: int, rotation: int) -> Dictionary:
	var materials: Dictionary[Vector2i, int] = {}
	var items: Dictionary[Vector2i, int] = {}
	for building in plan.get("buildings", []):
		if not building.finish: continue
		var room_bounds: Rect2i = building.bounds
		for y in range(room_bounds.position.y, room_bounds.end.y):
			for x in range(room_bounds.position.x, room_bounds.end.x):
				materials[Vector2i(x, y)] = building.finish
	var props: Dictionary = plan.get("fixtures", {})
	var clearings: Array[Rect2i] = []
	clearings.assign(plan.get("yards", []))
	var occupied := bool(plan.get("village", false) or plan.get("outpost", false))
	if occupied:
		for building in plan.buildings:
			clearings.append(building.bounds.grow(1))
		# Crowns project north over their roots. Leave another cell clear
		# on the viewer's side of each street, even after site rotation.
		var front: Vector2i = [Vector2i.DOWN, Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT][rotation]
		# The root may fit in the next cell but the crown would swallow a
		# line of washing or a vegetable bed. Allow a narrow working apron.
		for at: Vector2i in props:
			if plan.rows[at.y][at.x] != " ": continue
			clearings.append(Rect2i(at - Vector2i.ONE, Vector2i(3, 3)).expand(at + front * 2))
		for y in plan.rows.size():
			var row: String = plan.rows[y]
			for x in row.length():
				if row[x] == ":":
					var verge = Rect2i(x - 1, y - 1, 3, 3)
					clearings.append(verge.merge(Rect2i(verge.position + front, verge.size)))
	var site = Rect2i(0, 0, plan.rows[0].length(), plan.rows.size())
	for clearing in clearings:
		var yard_bounds = site.intersection(clearing)
		for y in range(yard_bounds.position.y, yard_bounds.end.y):
			for x in range(yard_bounds.position.x, yard_bounds.end.x):
				if plan.rows[y][x] == " ": items[Vector2i(x, y)] = Art.YARD
	for at: Vector2i in props:
		if not damage.floors.has(at):
			items[at] = Art.FIXTURES.find(props[at])
	if plan.has("remnants"): Furnishings.fit_remnants(plan, items, damage, rotation)
	var fittings = Furnishings.new()
	for building in plan.get("buildings", []):
		fittings.fit(building, items, damage, rotation, occupied)
	# One or two fallen stones at the end of a broken wall read more
	# clearly than rubble on every missing cell. Leave gateways clear.
	if not occupied:
		var fallen: Array[Vector2i] = []
		for at: Vector2i in damage.walls:
			var key = WorldTypes.coordinate_hash(at.x, at.y, seed_value)
			if key % 6 or fallen.any(func(p): return p.distance_squared_to(at) < 16): continue
			var attached = false
			var gate = false
			for direction in TerrainGenerationContext.NEIGHBORS:
				var next = at + direction
				if next.y < 0 or next.y >= plan.rows.size() or next.x < 0 or next.x >= plan.rows[0].length(): continue
				var mark: String = plan.rows[next.y][next.x]
				if mark == "#" and not damage.walls.has(next): attached = true
				if mark in [":", "+"] or props.has(next): gate = true
			if attached and not gate:
				items[at] = Art.FIXTURES.find("rubble" if key & 8 else "debris")
				fallen.append(at)
				if fallen.size() == 3: break
	return {"materials": materials, "items": items}
