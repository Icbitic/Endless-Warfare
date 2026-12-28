extends RefCounted

# Two bands of indirect light (lamp, hearth) travel along the floor. Cache
# them in the unused end of the ground strip, including in compact chunks.
const P = preload("res://core/world/settlement_art.gd").Part
const L = WorldTypes.Layer
const SOURCES = {P.LAMP: 0, P.STOVE: 1, P.FORGE: 1}
const KNEE = 0.095
const DIRECTIONS = [Vector2i.UP, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.DOWN]
# North, west, east and south share these pairs of corners with a door.
const DOOR_EDGE = [Vector2i(2,3), Vector2i(1,3), Vector2i(0,2), Vector2i(0,1)]
const WALL = -1
const OUTSIDE = -2
const DOOR = -3
# Reserve one cell for the wall faces and one for shared floor corners.
const STEPS = WoodlandDetails.HALO - 2

var _cells: Array[Vector2i] = []
var _index: Dictionary[Vector2i, int] = {}
var _adjacent = PackedInt32Array()
var _covered = PackedByteArray()
var _energy = PackedVector2Array()

func _cell(p: Vector2i, interiors: Dictionary, area: Rect2i, surface: Callable) -> int:
	if _index.has(p): return _index[p]
	var part: int = interiors.get(p, -1)
	if not area.has_point(p): return OUTSIDE
	# Negative values stop traversal. Each floor retains one ceiling bit.
	var kind: int = surface.call(p)
	if kind == WALL: return WALL
	if part == P.DOOR or part == P.SIDE_DOOR: return DOOR
	if kind == OUTSIDE: return OUTSIDE
	var index = _cells.size()
	_index[p] = index
	_cells.append(p)
	_covered.append(kind)
	return index

func stamp(field: Dictionary, ground: IslandGround, bounds: Rect2i, interiors: Dictionary) -> void:
	_energy = _solve(bounds,interiors,func(p: Vector2i) -> int:
		if ground.has_layer(p, L.WALL): return WALL
		if not ground.has_layer(p, L.FLOOR): return OUTSIDE
		var roof := ground.world.get_cell(p.x,p.y,L.ROOF)
		return int(ground.world.content.has_flag(roof, ContentCatalog.Flag.PROVIDES_SHELTER)))
	if not _energy.is_empty(): _pack(field,bounds,_energy)

# Use exactly the same interior sample for a pane and its pool on the sill.
func brightness(p: Vector2i) -> float:
	if _energy.is_empty() or not _index.has(p): return 0.0
	var pair = _energy[_index[p]]
	return _fill(pair.x + pair.y)

# At map scale the whole tile occupies one or two samples. Integrate the
# direct and indirect components together here. The sky clock stays live.
func overview(bounds: Rect2i, interiors: Dictionary, objects: Dictionary) -> Dictionary:
	var content := ContentCatalog.built_in()
	var light = _solve(bounds,interiors,func(p: Vector2i) -> int:
		if objects.has(Vector3i(p.x,p.y,L.WALL)): return WALL
		if not objects.has(Vector3i(p.x,p.y,L.FLOOR)): return OUTSIDE
		var roof: int = objects.get(Vector3i(p.x,p.y,L.ROOF), -1)
		return int(content.has_flag(roof, ContentCatalog.Flag.PROVIDES_SHELTER)))
	var levels = {}
	for i in light.size():
		var sum = light[i].x + light[i].y
		if sum <= 0.0 or not bounds.has_point(_cells[i]): continue
		var bounce = _fill(sum)
		levels[_cells[i]] = 0.37 * bounce + 0.63 * smoothstep(0.12,1.75,sum)
	return levels

func _solve(bounds: Rect2i, interiors: Dictionary, surface: Callable) -> PackedVector2Array:
	# Visit only floor connected to a working light. A wall or a closed
	# door returns light to the room, an open edge lets it escape.
	var area = bounds.grow(WoodlandDetails.HALO)
	# Source cells occupy the first slots, followed by reachable floor.
	var sources = PackedVector2Array()
	for p in interiors:
		var part = interiors[p]
		if SOURCES.has(part) and _cell(p,interiors,area,surface) >= 0:
			sources.append(Vector2(1,0) if SOURCES[part] == 0 else Vector2(0,0.85))
	if sources.is_empty(): return PackedVector2Array()
	# An outside receiver can be two cells beyond a window. Include
	# the floor touching its inside face even when both are off-chunk.
	var apron = bounds.grow(3)
	var visible = false
	var cursor = 0
	while cursor < _cells.size():
		var cell = _cells[cursor]
		if apron.has_point(cell): visible = true
		for step in DIRECTIONS:
			_adjacent.append(_cell(cell+step,interiors,area,surface))
		cursor += 1
	if not visible: return PackedVector2Array()
	return TerrainKernel.room_bounce(_adjacent,sources,_covered,STEPS,OUTSIDE)

# Share samples at the four corners, never filtering through a diagonal
# crack between sealed rooms. On a wall store four independent face values.
func _corner(i: int, x: int, y: int, light: PackedVector2Array) -> Vector2:
	var a = _adjacent[i*4+x]
	var b = _adjacent[i*4+y]
	var diagonal = _adjacent[a*4+y] if a >= 0 else (_adjacent[b*4+x] if b >= 0 else WALL)
	var sum = light[i]
	if a >= 0: sum += light[a]
	if b >= 0: sum += light[b]
	if diagonal >= 0: sum += light[diagonal]
	return sum / float(1 + int(a >= 0) + int(b >= 0) + int(diagonal >= 0))

func _pack(field: Dictionary, bounds: Rect2i, light: PackedVector2Array) -> void:
	var data: PackedByteArray = field.values
	var stride: int = field.size.x
	var base: int = (field.size.y - IslandGround.FIELD_SIZE) * stride + IslandGround.FIELD_SIZE * 2
	var apron = bounds.grow(1)
	for i in _cells.size():
		var p = _cells[i]
		if not apron.has_point(p): continue
		for k in 4:
			if bounds.has_point(p):
				var local = p - bounds.position
				var energy = _corner(i,1 + k % 2,3 * (k / 2),light)
				_store(data,(base + local.y * stride + local.x) * 4 + k,energy)
			if _adjacent[i*4+k] == DOOR:
				var door = p + DIRECTIONS[k]
				if not bounds.has_point(door): continue
				var delta = door - bounds.position
				var offset = (base + delta.y * stride + delta.x) * 4
				# Only the edge facing into this room picks up its colour.
				var pair: Vector2i = DOOR_EDGE[k]
				_store(data,offset+pair.x,light[i], 0.30)
				_store(data,offset+pair.y,light[i], 0.30)
			if _adjacent[i*4+k] == WALL:
				var wall = p + DIRECTIONS[k]
				if not bounds.has_point(wall): continue
				var face = wall - bounds.position
				_store(data,(base + face.y * stride + face.x) * 4 + 3-k,light[i])
	field.values = data

# Perceived brightness follows a cube root. A few rays at the far
# end of a hall still colour the floor without washing out the hearth.
static func _fill(energy: float) -> float:
	return pow(energy / (energy + KNEE), 1.0 / 3.0)

static func _store(data: PackedByteArray, index: int, energy: Vector2, reflectance: float = 1.0) -> void:
	# Roll off strong sources together so a lamp and a hearth can share a
	# room without clipping the channel ratio or whitening the shadows.
	var sum = energy.x + energy.y
	var exposure = (255.0 * reflectance) * _fill(sum) / sum if sum > 0.0 else 0.0
	data[index] = roundi(energy.x * exposure)
	data[index + IslandGround.FIELD_SIZE*4] = roundi(energy.y * exposure)
