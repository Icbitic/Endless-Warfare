class_name MeadowPattern
extends RefCounted

# Frozen source pigments and native addresses; workers never access resources.
const SIDE = 128
const WORLD_PERIOD = 65536
const ATLAS_SIDE = SIDE * 16
# The source pigment field controls where short cover grows. Plain meadow
# rendering keeps this distribution but uses one ground pigment instead.
const PIGMENT_CENTER = Vector3(123.0, 156.0, 67.0) / 255.0
const PIGMENT_CONTRAST = 0.55
var pigment_offset = Vector3.ZERO
var _coordinates = PackedByteArray()
var _luminance = PackedFloat32Array()
var _mean = 0.0
var _span = 1.0

func _init(art: Image, coordinates: Image) -> void:
	assert(art.get_size() == Vector2i(SIDE, SIDE) * 2)
	assert(coordinates.get_size() == Vector2i.ONE * ATLAS_SIDE)
	var addresses = coordinates.duplicate()
	addresses.convert(Image.FORMAT_RG8)
	_coordinates = addresses.get_data()
	var source_mean = Vector3.ZERO
	for y in range(SIDE):
		for x in range(SIDE):
			var color = art.get_pixel(x * 2, y * 2)
			source_mean += Vector3(color.r, color.g, color.b)
	pigment_offset = PIGMENT_CENTER - source_mean / float(SIDE * SIDE) * PIGMENT_CONTRAST
	_luminance.resize(SIDE * SIDE)
	for y in range(SIDE):
		for x in range(SIDE):
			var value = pigment(art.get_pixel(x * 2, y * 2)).get_luminance()
			_luminance[y * SIDE + x] = value
			_mean += value
	_mean /= _luminance.size()
	var variance = 0.0
	for value in _luminance:
		variance += (value - _mean) * (value - _mean)
	_span = maxf(0.001, sqrt(variance / _luminance.size()) * 3.0)

func pigment(source: Color) -> Color:
	var color = (Vector3(source.r, source.g, source.b) * PIGMENT_CONTRAST + pigment_offset).clamp(Vector3.ZERO, Vector3.ONE)
	return Color8(roundi(color.x * 255.0), roundi(color.y * 255.0), roundi(color.z * 255.0))

static func _corner(corner: Vector2i, seed_value: int) -> int:
	var value = ((corner.x & 511) * 251 ^ (corner.y & 511) * 241 ^ (seed_value & 65535) * 17) & 65535
	value = ((value ^ (value >> 7)) * 251) & 65535
	value = ((value ^ (value >> 5)) * 241) & 65535
	return value & 3

static func _tile(cell: Vector2i, seed_value: int) -> int:
	return _corner(cell, seed_value) | (_corner(cell + Vector2i.RIGHT, seed_value) << 2) \
		| (_corner(cell + Vector2i.DOWN, seed_value) << 4) | (_corner(cell + Vector2i.ONE, seed_value) << 6)

func _address(point: Vector2i, tile: int) -> int:
	var x = (tile & 15) * SIDE + (point.x & 127)
	var y = (tile >> 4) * SIDE + (point.y & 127)
	var index = (y * ATLAS_SIDE + x) * 2
	return _coordinates[index + 1] * SIDE + _coordinates[index]

func source_pixel(world_pixel: Vector2i, seed_value: int) -> Vector2i:
	var point = Vector2i(posmod(world_pixel.x, WORLD_PERIOD), posmod(world_pixel.y, WORLD_PERIOD))
	var index = _address(point, _tile(point / SIDE, seed_value))
	return Vector2i(index % SIDE, index / SIDE)

func cover(world_pixel: Vector2i, seed_value: int) -> float:
	var point = Vector2i(posmod(world_pixel.x, WORLD_PERIOD), posmod(world_pixel.y, WORLD_PERIOD))
	return _cover(_address(point, _tile(point / SIDE, seed_value)))

func _cover(index: int) -> float:
	return clampf(0.5 + (_mean - _luminance[index]) / _span, 0.0, 1.0)

func cover_cells(origin: Vector2i, width: int, seed_value: int) -> PackedFloat32Array:
	var start = Vector2i(posmod(origin.x * 8 + 4, WORLD_PERIOD), posmod(origin.y * 8 + 4, WORLD_PERIOD))
	var first = start / SIDE
	var last = (start + Vector2i.ONE * ((width - 1) * 8)) / SIDE
	var columns = last.x - first.x + 1
	var tiles = PackedInt32Array()
	tiles.resize(columns * (last.y - first.y + 1))
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			tiles[(y - first.y) * columns + x - first.x] = _tile(Vector2i(x, y), seed_value)
	var values = PackedFloat32Array()
	values.resize(width * width)
	for y in range(width):
		var py = start.y + y * 8
		var row = (py / SIDE - first.y) * columns
		for x in range(width):
			var px = start.x + x * 8
			var tile = tiles[row + px / SIDE - first.x]
			values[y * width + x] = _cover(_address(Vector2i(px, py), tile))
	return values
