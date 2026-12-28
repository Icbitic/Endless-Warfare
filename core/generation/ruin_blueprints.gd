class_name RuinBlueprints
extends RefCounted

# Worker-owned layout data. '+' keeps doors open; spaces leave natural ground.
# Layout composition is independent of site selection, decay and tile painting.
const SMALL = [
	{"id": "cabin", "rows": [
		"     :     ", "#####+#####", "#.........#",
		"#.........#", "#.........#", "+.........+",
		"#.........#", "#####+#####", "     :     ",
	]},
	{"id": "rooms", "rows": [
		"######+######", "#.....#.....#", "#.....+.....#",
		"#.....#.....#", "+.....#.....+", "#.....+.....#",
		"#.....#.....#", "######+######", "      :      ",
	]},
	{"id": "farmstead", "rows": [
		"#######+####   ", "#..........#   ", "#..........#===",
		"+..........+  =", "#..........#  =", "###+########   ",
		"   :          =", "   :          =", "== : ==  == ===",
	]},
]

# A gate and the cell just outside it must rotate about the same footprint.
static func rotate_cell(pos: Vector2i, dimensions: Vector2i, turns: int) -> Vector2i:
	match turns:
		1: return Vector2i(dimensions.y - 1 - pos.y, pos.x)
		2: return Vector2i(dimensions.x - 1 - pos.x, dimensions.y - 1 - pos.y)
		3: return Vector2i(pos.y, dimensions.x - 1 - pos.x)
	return pos

static func small(variant: int = 0) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	result.assign(SMALL)
	result.append(_lodge(variant))
	result.append(_sheds())
	return result

static func large(variant: int = 0) -> Array[Dictionary]:
	return [_compound(variant), _manor(variant), _farm(variant), _workshop(variant), _chapel(variant), _gatehouse(variant)]

static func _compound(variant: int) -> Dictionary:
	var rows = _canvas(Vector2i(37, 27))
	# Three inhabited wings surround a large grass courtyard, open to the south.
	_room(rows, Rect2i(2, 2, 33, 8))
	_room(rows, Rect2i(2, 9, 9, 16))
	_room(rows, Rect2i(26, 9, 9, 16))
	for x in [12, 24]:
		_line(rows, Vector2i(x, 3), Vector2i(x, 8), "#")
		_put(rows, Vector2i(x, 5 + variant % 3), "+")
	for x in [6, 30]:
		_put(rows, Vector2i(x, 9), "+")
		var split = 15 + variant % 3
		_line(rows, Vector2i(x - 3, split), Vector2i(x + 3, split), "#")
		_put(rows, Vector2i(x, split), "+")
	for pos in [Vector2i(18, 2), Vector2i(18, 9), Vector2i(2, 13), Vector2i(10, 13), Vector2i(26, 13), Vector2i(34, 13)]:
		_put(rows, pos, "+")
	_line(rows, Vector2i(11, 24), Vector2i(25, 24), "=")
	_line(rows, Vector2i(11, 13), Vector2i(25, 13), ":")
	_line(rows, Vector2i(18, 10), Vector2i(18, 26), ":")
	_line(rows, Vector2i(0, 13), Vector2i(1, 13), ":")
	_line(rows, Vector2i(35, 13), Vector2i(36, 13), ":")
	_line(rows, Vector2i(18, 0), Vector2i(18, 1), ":")
	return {"id": "courtyard_compound", "rows": rows, "wall_decay": [0.10, 0.18], "floor_loss": 0.05}

static func _manor(variant: int) -> Dictionary:
	var rows = _canvas(Vector2i(31, 25))
	_building(rows, [Rect2i(2, 2, 25, 9), Rect2i(2, 10, 10, 13)])
	# An L-shaped house, a porch and detached store face the same open yard.
	for x in [11, 19]:
		_line(rows, Vector2i(x, 3), Vector2i(x, 9), "#")
		_put(rows, Vector2i(x, 5 + variant % 3), "+")
	for y in [10, 17]:
		_line(rows, Vector2i(3, y), Vector2i(11, y), "#")
		_put(rows, Vector2i(6, y), "+")
	_fill(rows, Rect2i(12, 11, 9, 3), ".")
	_room(rows, Rect2i(17, 16, 12, 7))
	for pos in [Vector2i(15, 2), Vector2i(16, 10), Vector2i(2, 14), Vector2i(11, 19), Vector2i(6, 22), Vector2i(17, 19), Vector2i(28, 19)]:
		_put(rows, pos, "+")
	_line(rows, Vector2i(15, 0), Vector2i(15, 1), ":")
	_line(rows, Vector2i(0, 14), Vector2i(1, 14), ":")
	_line(rows, Vector2i(6, 23), Vector2i(6, 24), ":")
	_line(rows, Vector2i(16, 14), Vector2i(16, 19), ":")
	_line(rows, Vector2i(12, 19), Vector2i(16, 19), ":")
	_line(rows, Vector2i(29, 19), Vector2i(30, 19), ":")
	return {"id": "manor", "rows": rows, "wall_decay": [0.12, 0.22], "floor_loss": 0.06}

static func _farm(variant: int) -> Dictionary:
	var rows = _canvas(Vector2i(41, 27))
	_room(rows, Rect2i(20, 2, 20, 23), "=")
	_fill(rows, Rect2i(21, 3, 18, 21), " ")
	_building(rows, [Rect2i(2, 2, 17, 8), Rect2i(2, 9, 10, 6)])
	_line(rows, Vector2i(10, 3), Vector2i(10, 8), "#")
	_put(rows, Vector2i(10, 5 + variant % 3), "+")
	# A broad barn with a side aisle and storage bays, separate from the house.
	_room(rows, Rect2i(25, 5, 14, 13))
	var divider = 30 + variant % 3
	_line(rows, Vector2i(divider, 6), Vector2i(divider, 16), "#")
	_put(rows, Vector2i(divider, 11), "+")
	_line(rows, Vector2i(divider + 1, 10), Vector2i(37, 10), "#")
	_put(rows, Vector2i(35, 10), "+")
	_room(rows, Rect2i(4, 20, 10, 5))
	for pos in [Vector2i(2, 6), Vector2i(18, 6), Vector2i(10, 14), Vector2i(25, 11), Vector2i(38, 11), Vector2i(10, 20), Vector2i(10, 24)]:
		_put(rows, pos, "+")
	_line(rows, Vector2i(0, 6), Vector2i(1, 6), ":")
	for pos in TrailCurve.cubic(Vector2(19, 6), Vector2(23, 6), Vector2(21, 11), Vector2(24, 11)):
		_put(rows, pos, ":")
	_line(rows, Vector2i(23, 11), Vector2i(23, 26), ":")
	_line(rows, Vector2i(39, 11), Vector2i(40, 11), ":")
	_line(rows, Vector2i(10, 15), Vector2i(10, 19), ":")
	_line(rows, Vector2i(10, 25), Vector2i(10, 26), ":")
	return {"id": "farm_compound", "rows": rows, "wall_decay": [0.10, 0.20], "floor_loss": 0.05}

static func _workshop(variant: int) -> Dictionary:
	var rows = _canvas(Vector2i(35, 27))
	_room(rows, Rect2i(13, 16, 21, 9), "=")
	_fill(rows, Rect2i(14, 17, 19, 7), " ")
	_building(rows, [Rect2i(2, 2, 17, 11), Rect2i(18, 6, 7, 7)])
	var divider = 10 + variant % 3
	_line(rows, Vector2i(divider, 3), Vector2i(divider, 11), "#")
	_put(rows, Vector2i(divider, 7), "+")
	_room(rows, Rect2i(27, 3, 7, 14))
	_room(rows, Rect2i(2, 19, 9, 6))
	_fill(rows, Rect2i(13, 13, 11, 3), ".")
	for pos in [Vector2i(2, 7), Vector2i(14, 2), Vector2i(14, 12), Vector2i(33, 10), Vector2i(30, 16), Vector2i(10, 21)]:
		_put(rows, pos, "+")
	_line(rows, Vector2i(0, 7), Vector2i(1, 7), ":")
	_line(rows, Vector2i(14, 0), Vector2i(14, 1), ":")
	_put(rows, Vector2i(34, 10), ":")
	_line(rows, Vector2i(14, 16), Vector2i(14, 21), ":")
	_line(rows, Vector2i(11, 21), Vector2i(34, 21), ":")
	_line(rows, Vector2i(30, 17), Vector2i(30, 20), ":")
	_line(rows, Vector2i(20, 22), Vector2i(20, 26), ":")
	return {"id": "workshop_yard", "rows": rows, "wall_decay": [0.14, 0.24], "floor_loss": 0.07}

static func _chapel(variant: int) -> Dictionary:
	var rows = _canvas(Vector2i(31, 29))
	_building(rows, [Rect2i(10, 2, 11, 23), Rect2i(3, 10, 25, 8)])
	# A long nave, side alcoves and detached tower give a cross-shaped footprint.
	for x in [8, 22]:
		_line(rows, Vector2i(x, 11), Vector2i(x, 16), "#")
		_put(rows, Vector2i(x, 13 + variant % 2), "+")
	_line(rows, Vector2i(11, 19), Vector2i(19, 19), "#")
	_put(rows, Vector2i(15, 19), "+")
	_room(rows, Rect2i(22, 21, 7, 6))
	for pos in [Vector2i(15, 2), Vector2i(3, 14), Vector2i(27, 14), Vector2i(15, 24), Vector2i(22, 24), Vector2i(25, 26)]:
		_put(rows, pos, "+")
	_line(rows, Vector2i(15, 0), Vector2i(15, 1), ":")
	_line(rows, Vector2i(0, 14), Vector2i(2, 14), ":")
	_line(rows, Vector2i(28, 14), Vector2i(30, 14), ":")
	_line(rows, Vector2i(15, 25), Vector2i(15, 28), ":")
	_line(rows, Vector2i(16, 26), Vector2i(21, 26), ":")
	_line(rows, Vector2i(21, 24), Vector2i(21, 25), ":")
	_line(rows, Vector2i(25, 27), Vector2i(25, 28), ":")
	return {"id": "chapel", "rows": rows, "wall_decay": [0.12, 0.22], "floor_loss": 0.06}

static func _gatehouse(variant: int) -> Dictionary:
	var rows = _canvas(Vector2i(35, 23))
	_room(rows, Rect2i(2, 2, 31, 20), "=")
	_fill(rows, Rect2i(3, 3, 29, 18), " ")
	_building(rows, [Rect2i(4, 2, 25, 7), Rect2i(4, 8, 8, 3), Rect2i(21, 8, 8, 3)])
	for x in [11, 21]:
		_line(rows, Vector2i(x, 3), Vector2i(x, 7), "#")
		_put(rows, Vector2i(x, 4 + variant % 3), "+")
	_room(rows, Rect2i(5, 15, 8, 5))
	_room(rows, Rect2i(22, 15, 8, 5))
	for pos in [Vector2i(17, 2), Vector2i(17, 8), Vector2i(8, 15), Vector2i(25, 15)]:
		_put(rows, pos, "+")
	# A guarded crossing, two lodges and a rear gate, rather than a room grid.
	_line(rows, Vector2i(0, 12), Vector2i(34, 12), ":")
	_line(rows, Vector2i(17, 0), Vector2i(17, 1), ":")
	_line(rows, Vector2i(17, 9), Vector2i(17, 22), ":")
	_line(rows, Vector2i(8, 13), Vector2i(8, 14), ":")
	_line(rows, Vector2i(25, 13), Vector2i(25, 14), ":")
	return {"id": "gatehouse", "rows": rows, "wall_decay": [0.10, 0.20], "floor_loss": 0.05}

static func _lodge(variant: int) -> Dictionary:
	var rows = _canvas(Vector2i(17, 13))
	_building(rows, [Rect2i(2, 2, 13, 6), Rect2i(2, 7, 7, 4)])
	_line(rows, Vector2i(9, 3), Vector2i(9, 6), "#")
	_put(rows, Vector2i(9, 4 + variant % 2), "+")
	for pos in [Vector2i(8, 2), Vector2i(2, 5), Vector2i(6, 10)]:
		_put(rows, pos, "+")
	_line(rows, Vector2i(8, 0), Vector2i(8, 1), ":")
	_line(rows, Vector2i(0, 5), Vector2i(1, 5), ":")
	_line(rows, Vector2i(6, 11), Vector2i(6, 12), ":")
	return {"id": "l_shaped_lodge", "rows": rows}

static func _sheds() -> Dictionary:
	var rows = _canvas(Vector2i(19, 11))
	_room(rows, Rect2i(2, 2, 7, 7))
	_room(rows, Rect2i(11, 3, 6, 6))
	for pos in [Vector2i(2, 5), Vector2i(8, 5), Vector2i(11, 5), Vector2i(16, 5), Vector2i(5, 2)]:
		_put(rows, pos, "+")
	_line(rows, Vector2i(0, 5), Vector2i(1, 5), ":")
	_line(rows, Vector2i(9, 5), Vector2i(10, 5), ":")
	_line(rows, Vector2i(17, 5), Vector2i(18, 5), ":")
	_line(rows, Vector2i(5, 0), Vector2i(5, 1), ":")
	return {"id": "twin_sheds", "rows": rows}

static func _building(rows: Array[String], blocks: Array[Rect2i]) -> void:
	# Union of wings: shared edges become interior space instead of doubled walls.
	var cells: Dictionary[Vector2i, bool] = {}
	for rect in blocks:
		for y in range(rect.position.y, rect.end.y):
			for x in range(rect.position.x, rect.end.x):
				cells[Vector2i(x, y)] = true
	for pos in cells:
		var boundary = false
		for step in TerrainGenerationContext.NEIGHBORS:
			boundary = boundary or not cells.has(pos + step)
		_put(rows, pos, "#" if boundary else ".")

static func _canvas(size: Vector2i) -> Array[String]:
	var rows: Array[String] = []
	for _y in range(size.y):
		rows.append(" ".repeat(size.x))
	return rows

static func _room(rows: Array[String], rect: Rect2i, wall: String = "#") -> void:
	_fill(rows, rect, ".")
	_line(rows, rect.position, Vector2i(rect.end.x - 1, rect.position.y), wall)
	_line(rows, Vector2i(rect.position.x, rect.end.y - 1), rect.end - Vector2i.ONE, wall)
	_line(rows, rect.position, Vector2i(rect.position.x, rect.end.y - 1), wall)
	_line(rows, Vector2i(rect.end.x - 1, rect.position.y), rect.end - Vector2i.ONE, wall)

static func _fill(rows: Array[String], rect: Rect2i, mark: String) -> void:
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			_put(rows, Vector2i(x, y), mark)

static func _line(rows: Array[String], start: Vector2i, end: Vector2i, mark: String) -> void:
	var difference = end - start
	var step = Vector2i(signi(difference.x), signi(difference.y))
	for index in range(maxi(absi(difference.x), absi(difference.y)) + 1):
		_put(rows, start + step * index, mark)

static func _put(rows: Array[String], pos: Vector2i, mark: String) -> void:
	rows[pos.y] = rows[pos.y].substr(0, pos.x) + mark + rows[pos.y].substr(pos.x + 1)
