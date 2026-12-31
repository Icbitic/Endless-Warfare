extends RefCounted

const STRIDE = OverviewLandscape.STRIDE
const GRID = OverviewLandscape.GRID
const OBJECTS = OverviewLandscape.OBJECTS

static func sample_levels(levels: Array, point: Vector2i, sample_step: int, offset: int = 0) -> Color:
	var level = 0
	var scale = 1
	while level + 1 < levels.size() and STRIDE * scale < sample_step:
		level += 1
		scale *= 2
	return sample(levels[level], point, offset, scale)

static func sample(fields: Dictionary, point: Vector2i, offset: int = 0, scale: int = 1) -> Color:
	var period = STRIDE * scale
	var grid = Vector2i(WorldTypes.floor_div(point.x, period), WorldTypes.floor_div(point.y, period))
	var fraction = Vector2(posmod(point.x, period), posmod(point.y, period)) / period - Vector2.ONE * 0.5
	var first = grid + Vector2i(fraction.floor())
	var weight = fraction - fraction.floor()
	return _at(fields, first, offset).lerp(_at(fields, first + Vector2i.RIGHT, offset), weight.x).lerp(
		_at(fields, first + Vector2i.DOWN, offset).lerp(_at(fields, first + Vector2i.ONE, offset), weight.x), weight.y)

static func _at(fields: Dictionary, grid: Vector2i, offset: int) -> Color:
	var coords = Vector2i(WorldTypes.floor_div(grid.x, GRID), WorldTypes.floor_div(grid.y, GRID))
	if not fields.has(coords): return Color(0, 0, 0, 0)
	return fields[coords][offset + posmod(grid.y, GRID) * GRID + posmod(grid.x, GRID)]
