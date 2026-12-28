extends RefCounted

# The plan is measured from the far wall towards the street. Turn the
# artwork with the plan, but always show a table's south face to the camera.
const Art = preload("res://core/world/settlement_art.gd")
const P = Art.Part
var _items: Dictionary
var _damage: Dictionary
var _origin: Vector2i
var _side: Vector2i
var _front: Vector2i
var _turns: int
var _aisle: int
var _span: int
var _depth: int

func fit(building: Dictionary, items: Dictionary, damage: Dictionary, rotation: int, lived_in: bool) -> void:
	var bounds: Rect2i = building.bounds
	var key: int = building.key
	var door: Vector2i = building.door
	_front = (door - bounds.get_center()).sign()
	_side = Vector2i(_front.y, -_front.x)
	if key & 1: _side = -_side
	_turns = rotation
	_items = items
	_damage = damage.floors
	_span = (bounds.size.x if _front.y else bounds.size.y) - 2
	_depth = (bounds.size.y if _front.y else bounds.size.x) - 2
	var back = door - _front * _depth
	_origin = (back - _side * _span).clamp(bounds.position + Vector2i.ONE, bounds.end - Vector2i.ONE * 2)
	_aisle = absi(back.x - _origin.x) + absi(back.y - _origin.y)
	# A doorway is a floor with a cutaway leaf. Destroyed jambs leave an
	# empty breach, while an abandoned building just keeps its sill and posts.
	_entrance(door, _side, items, damage, rotation, lived_in)
	var right = _span - 1
	var end = _depth - 1
	if not lived_in and building.role in ["house", "cottage", "lodge", "bunkhouse", "store", "fish"]:
		# Fabric disappears before the ironwork and masonry. The last
		# closed chest and pieces of crockery trace the former layout.
		_one(right, 0, P.COLD_STOVE if building.role != "store" else P.KEG)
		_one(0, 0, P.CHEST)
		_one(1, 1, P.RUINED)
		_one(right, end, P.BOX)
		return
	var town: String = building.get("town", "")
	match building.role:
		"cottage": _cottage(town, key)
		"house", "lodge", "bunkhouse": _home(building.role, key)
		"inn": _inn(key)
		"store", "fish": _store(building.role == "fish", key)
		"potter": _pottery()
		"smith", "joiner": _workshop(building.role == "smith", key, lived_in)
		"grain": _granary()
		"bakery": _bakery()
		"weaver": _weaver(not town.is_empty())
		"press": _press_room(not town.is_empty())
		"rigging": _sail_loft()
		"charts":
			_pair(0, 0, _side, P.BOOKS)
			_one(0, 1, P.LAMP)
			_one(1, 1, P.WRITING)
			_one(1, 2, P.CHAIR)
			_pair(right, 0, _front, P.WORKBENCH)
			_one(right, end, P.CHEST)
			_one(0, end, P.SLATE)
		"tower":
			_one(0, 0, P.BOX)
			_one(right, 0, P.CHEST)
			_one(right, end, P.RUINED)
		"abandoned":
			_one(0, 0, P.RUINED)
			_one(right, 0, P.KEG)
			_one(1, end, P.RUINED)
		"shrine":
			_one(right, 0, P.CROCKS)
			_one(0, 0, P.SLATE)
			_pair(right, end, -_side, P.BENCH)
			_pair(0, end, _side, P.BENCH)
		_:
			assert(false, "Unknown room purpose " + building.role)

# A little workroom opens onto the street, with the bed lengthwise
# against the far wall. Tools and stock stay near the front counter.
func _cottage(town: String, key: int) -> void:
	var end = _depth - 1
	var counter = P.WORKBENCH
	var supply = P.TACKLE
	match town:
		"indigo_yard":
			counter = P.SAILCLOTH
			supply = P.WHEEL
		"netmakers_cove", "smokehouse_bay":
			counter = P.SAILCLOTH
		"kiln_terraces":
			supply = P.CROCKS
		"timber_wharf", "guild_yard":
			supply = P.WOOD
		"harvest_croft":
			supply = P.WHEAT
		"fruit_press":
			supply = P.KEG
		"caravan_court", "palm_market", "well_close":
			counter = P.BOOKS
			supply = P.WRITING
		_:
			_home("cottage", key)
			return
	_pair(0, 0, _side, P.BLUE if town == "indigo_yard" or key & 2 else P.RUST)
	_one(0, 1, P.LAMP)
	if _aisle >= 3: _one(2, 0, P.CHEST)
	if _depth > 5 or key & 4:
		_pair(1, 1, _front, P.RUNNER)
	_pair(0, end, _side, counter)
	_one(0, end - 1, supply)
	_one(1, end - 1, P.STOOL)
	_kitchen(key)

func _home(role: String, key: int) -> void:
	var end = _depth - 1
	var blanket = P.BLUE if key & 2 else P.RUST
	# Place the pillow against the wall, a light within reach and a
	# chest at the foot of the bed. Lodges have a second berth.
	_pair(0, 0, _front, blanket)
	_one(1, 0, P.LAMP)
	_one(0, 2, P.CHEST)
	if role == "bunkhouse":
		# Two rows of bunks flank a shared runner. The aisle to
		# the kitchen stays clear all the way through the room.
		var other = P.RUST if blanket == P.BLUE else P.BLUE
		_pair(0, end, -_front, blanket)
		_pair(3, 0, _front, other)
		_pair(3, end, -_front, other)
		_one(1, end, P.CHEST)
		_one(2, 0, P.BOX)
		_one(2, end, P.LAMP)
		_pair(1 + int(bool(key & 4)), 1, _front, P.RUNNER)
		_pair(4, 0, _front, P.PARTITION)
		_pair(4, end, -_front, P.PARTITION)
	elif role == "lodge":
		_pair(0, end, -_front, blanket)
		_one(1, end, P.CHEST)
		if _depth >= 7: _pair(0, 3, _front, P.BOOKS)
		if _aisle >= 4 and _depth >= 5:
			_pair(2, 0, _front, P.PARTITION)
			_pair(2, end, -_front, P.PARTITION)
			_pair(3, end / 2 - 1, _front, P.RUNNER)
			# A desk in the recess behind the screen.
			if _aisle >= 5:
				_one(3, end, P.WRITING)
				_one(3, end - 1, P.STOOL)
		elif _aisle >= 3: _pair(2, 1, _front, P.RUNNER)
	elif _depth >= 5:
		_pair(0, end, _side, P.BOOKS if key & 4 else P.PANTRY)
		if _aisle >= 3 or key & 16: _pair(1, 1, _front, P.RUNNER)
		if _aisle >= 4: _pair(2, 0, _front, P.PARTITION)
	_kitchen(key)

func _kitchen(key: int) -> void:
	var right = _span - 1
	var end = _depth - 1
	_one(right, 0, P.STOVE)
	var long_table = right - _aisle >= 3 and (right - _aisle > 3 or _depth > 6 or key & 8)
	_one(right-1, 0, P.WOOD)
	_pair(right, end, -_front, P.PANTRY)
	if right - _aisle == 3 and not long_table:
		# Put the table across the short wall and leave the full
		# row from the doorway aisle to the stove open.
		_pair(right, 2, -_side, P.DINING)
		_one(right-1, 3, P.CHAIR)
	elif long_table:
		var middle = end / 2
		var table = right - (2 if right > _aisle + 3 else 1)
		# Keep the row in front of the stove clear.
		_pair(table, middle, _front, P.DINING)
		_one(table-1, middle+1, P.CHAIR)
		if table == right-2: _one(table+1, middle, P.STOOL)
		elif _depth > 5: _one(table, middle+2, P.STOOL)
	else:
		_one(right, 2, P.WRITING)
		_one(right-1, 2, P.STOOL)

func _inn(key: int) -> void:
	var right = _span - 1
	var end = _depth - 1
	# Bench seating alongside the kitchen, with the short end of
	# the other table to the aisle. Leave a way in behind the bar.
	_one(0, 0, P.STOVE)
	_one(1, 0, P.WOOD)
	_pair(right, 0, -_side, P.PANTRY)
	if _depth == 4:
		# A shallow taproom seats guests at two window benches
		# with a shared service passage along the back counter.
		_one(right-2, 0, P.KEG)
		for side in [0, right-1]:
			_pair(side, end-1, _side, P.DINING)
			_pair(side, end, _side, P.BENCH)
		return
	_pair(0, end, _side, P.PANTRY)
	var inset = int(_aisle >= 4)
	var row = maxi(1, end / 2)
	if key & 8 and _aisle >= 4:
		# An end screen separates the seat from passing feet.
		_pair(0, 3, _front, P.PARTITION)
	var bench = right - _aisle >= 4 and _depth >= 6
	if bench:
		_pair(right-2, 0, -_side, P.BENCH)
	_pair(inset, row, _front, P.BENCH)
	_pair(inset + 1, row, _front, P.DINING)
	_one(inset + 2, row + 1, P.CHAIR)
	if inset and _depth >= 6 and not (key & 8): _one(inset + 1, row - 1, P.STOOL)
	_one(right, 1, P.KEG)
	if _depth >= 5:
		_one(right - 1, 2, P.BOWLS)
		if not bench: _one(right - 2, 0, P.LAMP)
	var corner = right - int(right - _aisle >= 4)
	_pair(corner, end - 1, -_side, P.DINING)
	_pair(corner, end, -_side, P.BENCH)
	_one(corner - 2, end - 1, P.STOOL)
	if _depth >= 6: _one(corner, end - 2, P.CHAIR)

func _store(fish: bool, key: int) -> void:
	var right = _span - 1
	var end = _depth - 1
	_pair(0, 0, _front, P.PANTRY)
	_pair(right, 0, -_side, P.BOOKS if key & 4 else P.PANTRY)
	# Keep one end of each shelf open. Incoming crates sit beside
	# the ledger, while the fishing gear stays by the entrance.
	_one(right, end, P.BOX)
	# The small stores keep a wall desk. Larger rooms have
	# a freestanding tally counter with space to unload behind it.
	if right - _aisle >= 3 and _depth >= 5:
		var counter = right - 1
		var at = end / 2
		if fish:
			_pair(counter, at, _side, P.WORKBENCH)
			_one(counter, at + 1, P.STOOL)
		else:
			_one(counter, at, P.WRITING)
			_one(counter, at + 1, P.STOOL)
			_one(right-2, 0, P.KEG if key & 8 else P.BOX)
	else:
		_one(right, end-1, P.WRITING)
		_one(right-1, end-1, P.STOOL)
	_one(1, 0, P.SACK)
	if _depth >= 5: _one(right, 1, P.SACK)
	if _depth >= 7: _pair(0, 3, _front, P.PANTRY)
	if _aisle >= 3 and _depth >= 5:
		# Stack goods behind the counter, by their use.
		_pair(1, 2, _side, P.SAILCLOTH if fish else P.PANTRY)
	elif _depth >= 6 and key & 8:
		_one(1, 3, P.TACKLE if fish else P.SACK)
	if fish:
		_pair(0, end, _side, P.SAILCLOTH)
		_one(0, end-1, P.TACKLE)
	else:
		_one(0, end, P.CHEST)
	if _depth >= 5 or not fish:
		if _aisle >= 3 and not fish: _one(0, end-1, P.KEG)
		elif _aisle < 3: _one(0, 2, P.KEG)

func _pottery() -> void:
	var right = _span - 1
	var end = _depth - 1
	_pair(0, 0, _front, P.PANTRY)
	_pair(right, 0, -_side, P.PANTRY)
	_one(0, 2, P.CROCKS)
	_one(1, 0, P.SACK)
	_one(right, end, P.CHEST)
	if right - _aisle >= 3:
		_pair(right-1, 2, _side, P.WORKBENCH)
		_one(right-1, 3, P.STOOL)
		_one(right, 1, P.BOWLS)
	else:
		_one(right-1, 2, P.BOWLS)
		_one(right, 2, P.STOOL)
	_one(0, end, P.CROCKS)
	_one(1, end, P.BOX)

func _workshop(smith: bool, key: int, lived_in: bool) -> void:
	var right = _span - 1
	var end = _depth - 1
	# Bring the working face off the wall. Leave the middle aisle
	# open and set finished work apart from the hearth or log pile.
	_one(0, 0, P.FORGE if smith else P.WOOD)
	_one(1, 0, P.WOOD if smith else P.BOX)
	_one(1, 2, P.ANVIL if smith else P.WHEEL)
	if _aisle >= 3:
		_one(0, 2, P.TACKLE if smith else P.SLATE)
		if key & 8: _one(0, 3, P.BOX if smith else P.WOOD)
	_one(0, end, P.KEG)
	if _aisle >= 3: _pair(1, end, _side, P.BENCH)
	_one(right, end, P.CHEST)
	_pair(right, 0, -_side, P.PANTRY)
	var work = right - int(right - _aisle >= 3)
	if key & 4 and right - _aisle >= 3:
		_pair(work, 2, _side, P.WORKBENCH)
		_one(work, 3, P.STOOL)
	else:
		_pair(work, 2, _front, P.WORKBENCH)
		_one(work-1, 2, P.STOOL)
	_one(right, 1, P.LAMP if lived_in else P.BOX)

func _bakery() -> void:
	var right = _span - 1
	var end = _depth - 1
	# The firewood is by the oven. Raw grain arrives on the other side
	# of the aisle and loaves leave from the counter nearest the door.
	_one(0, 0, P.STOVE)
	_one(0, 2, P.WOOD)
	_pair(1, 0, _side, P.PANTRY)
	_one(right, 0, P.SACK)
	_one(right, 1, P.WHEAT)
	_one(right - 2, 0, P.GRINDSTONE)
	_pair(1, 3, _side, P.DINING)
	_one(0, 3, P.BOWLS)
	_one(2, 4, P.STOOL)
	_one(right, 3, P.KEG)
	_pair(right - 2, end - 1, _side, P.PANTRY)
	_one(right, end - 1, P.LAMP)
	_one(0, end, P.CROCKS)

# Bolts from the drying yard go straight onto the cutting table.
# The other wall is a service aisle for the treadle and bobbins.
func _weaver(lit: bool) -> void:
	var right = _span - 1
	var end = _depth - 1
	_pair(0, 0, _front, P.PANTRY)
	_pair(1, 0, _side, P.SAILCLOTH)
	_pair(0, 3, _side, P.WORKBENCH)
	_one(1, 4, P.STOOL)
	_one(0, end, P.BOX)
	if lit:
		_one(right, 0, P.CROCKS)
		_one(right - 1, 0, P.SACK)
	else:
		_pair(right, 0, -_side, P.SAILCLOTH)
	_pair(right - 1, 2, _front, P.WORKBENCH)
	_one(right, 2, P.WHEEL)
	_one(right - 2, 3, P.STOOL)
	if lit:
		_one(0, 2, P.LAMP)
		_one(right, end, P.CHEST)
	else:
		_pair(right, end, -_side, P.SAILCLOTH)

func _press_room(lit: bool) -> void:
	var right = _span - 1
	var end = _depth - 1
	_one(0, 0, P.GRINDSTONE)
	_one(0, 2, P.BOX)
	_pair(1, 0, _side, P.WORKBENCH)
	_one(1, 3, P.BOWLS)
	_one(0, end, P.CROCKS)
	_pair(right, 0, -_side, P.PANTRY)
	_one(right, 1, P.KEG)
	_one(right, 2, P.KEG)
	if lit: _one(right - 1, end, P.LAMP)
	_one(right - 1, end - 1, P.WRITING)
	_one(right - 2, end - 1, P.CHAIR)
	_one(right, end, P.BOX)

func _granary() -> void:
	var right = _span - 1
	var end = _depth - 1
	_one(right, 0, P.SACK)
	_one(right, 2, P.WHEAT)
	_one(right, 1, P.SACK)
	_one(0, end, P.WHEAT)
	if _span >= 7 and _depth >= 6:
		# Separate milling from the weighing desk. Keep the
		# centre open to wheel sacks straight through the door.
		_one(1, 2, P.GRINDSTONE)
		_one(1, 0, P.BOWLS)
		_one(0, 2, P.SACK)
		_one(1, end-1, P.SACK)
		_one(right-2, 0, P.WHEAT)
		_one(right-1, end - 1, P.WRITING)
		_one(right-1, end - 2, P.STOOL)
	else:
		_one(1, end-1, P.GRINDSTONE)
	_one(0, end-1, P.SACK)
	_pair(0, 0, _front, P.PANTRY)
	_one(right, end, P.KEG)

func _sail_loft() -> void:
	var right = _span - 1
	var end = _depth - 1
	_pair(0, 0, _front, P.WORKBENCH)
	_pair(right, 0, -_side, P.SAILCLOTH)
	_one(0, 2, P.TACKLE)
	_one(1, 3, P.BOX)
	_one(right, 1, P.TACKLE)
	# One roll stays in storage and the open cloth lies on the
	# long side of the cutting table. The clear aisle runs between.
	_pair(right, end-1, -_front, P.SAILCLOTH)
	_one(right-1, end-2, P.STOOL)
	_one(right, end, P.CHEST)
	_one(0, end, P.KEG)
	_one(1, 1, P.STOOL)
	if _depth >= 6: _pair(0, end-1, _side, P.PANTRY)

func _fits(at: Vector2i) -> bool:
	var local = at - _origin
	var col = local.x * _side.x + local.y * _side.y
	var row = local.x * _front.x + local.y * _front.y
	return col != _aisle and col >= 0 and col < _span and row >= 0 and row < _depth \
		and not _damage.has(at) and not _items.has(at)

func _one(x: int, y: int, part: int) -> void:
	var at = _origin + _side * x + _front * y
	if _fits(at): _items[at] = Art.INTERIOR + part

func _pair(x: int, y: int, along: Vector2i, part: int) -> void:
	var at = _origin + _side * x + _front * y
	var other = at + along
	if not _fits(at) or not _fits(other): return
	_place_pair(_items, at, along, part, _turns)

static func _place_pair(items: Dictionary, at: Vector2i, along: Vector2i, part: int, turns: int) -> void:
	var other = at + along
	for turn in turns: along = Vector2i(-along.y, along.x)
	var reversed = along.x + along.y < 0
	if reversed and part in [P.BLUE, P.RUST]: part += 2
	var id = Art.INTERIOR + part + (Art.VERTICAL if along.y else 0)
	items[at] = id + int(reversed)
	items[other] = id + int(not reversed)

static func _entrance(door: Vector2i, side: Vector2i, items: Dictionary, damage: Dictionary,
		turns: int, lived_in: bool) -> void:
	if damage.walls.has(door - side) or damage.walls.has(door + side): return
	var across = (side.x != 0) != bool(turns % 2)
	items[door] = Art.INTERIOR + (P.DOOR if lived_in else P.JAMB) + int(not across)

static func fit_remnants(plan: Dictionary, items: Dictionary, damage: Dictionary, turns: int) -> void:
	for part: Vector3i in plan.remnants:
		var at = Vector2i(part.x, part.y)
		if damage.floors.has(at): continue
		var id = Art.INTERIOR + part.z
		var step = Art.other_half(id)
		if step == Vector2i.ZERO:
			items[at] = id
		elif not damage.floors.has(at + step):
			_place_pair(items, at, step, part.z % Art.VERTICAL, turns)
	# Along shared walls a '+' can also be an open arch or a step to
	# the street. Only a pair of surviving wall ends supports posts.
	var rows: Array = plan.rows
	for y in rows.size():
		var row: String = rows[y]
		var x = row.find("+")
		while x >= 0:
			if x > 0 and x + 1 < row.length() and row[x-1] == "#" and row[x+1] == "#":
				_entrance(Vector2i(x, y), Vector2i.RIGHT, items, damage, turns, false)
			elif y > 0 and y + 1 < rows.size() and rows[y-1][x] == "#" and rows[y+1][x] == "#":
				_entrance(Vector2i(x, y), Vector2i.DOWN, items, damage, turns, false)
			x = row.find("+", x + 1)
