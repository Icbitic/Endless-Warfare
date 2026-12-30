class_name WorldTypes
extends RefCounted

# Built-in IDs are pinned by the world manifest and generated native rules.
const Layer = BuiltinContent.Layer
const LAYER_COUNT = BuiltinContent.LAYER_COUNT
enum WaterBody { OCEAN, POND }
const Tile = BuiltinContent.Tile
# Map transforms, simulation positions and physical shadow lengths use world units.
const CELL_SIZE = 8
# Temperate artwork and the close-view render target share this native density.
const CELL_PIXELS = 16
const PIXELS_PER_UNIT = float(CELL_PIXELS) / CELL_SIZE
const CELL_METRES = 1.0
const CHUNK_SIZE = 32
const MAX_WORLD_SIZE = 4096
# Practical address range with headroom for region/feature halo arithmetic.
# Zero map size selects ocean addressing; it is never used as a finite extent.
const OCEAN_COORD_LIMIT = 1000000000

static func floor_div(value: int, divisor: int) -> int:
	@warning_ignore("integer_division")
	var result := value / divisor
	return result - 1 if value < 0 and value % divisor != 0 else result

static func coordinate_hash(x: int, y: int, salt: int) -> int:
	var value := (x * 73856093 ^ y * 19349663 ^ salt * 83492791) & 0x7fffffff
	value = ((value ^ (value >> 16)) * 0x45d9f3b) & 0x7fffffff
	return value ^ (value >> 16)

# Four well-separated samples per 2x2, all sixteen ranks per 4x4. With
# just two drawings, an irregular split avoids a visible checkerboard.
const SHAPE_RANK = [6,14,9,1, 10,2,5,13, 4,12,15,7, 0,8,3,11]
const PAIR_RANK = [0,10,13,9, 12,3,7,1, 5,15,8,4, 11,6,2,14]

static func patch_sample(cell: Vector2i, salt: int, jitter: float, pair: bool = false) -> float:
	var block = coordinate_hash(cell.x >> 2, cell.y >> 2, salt)
	var slot = (((cell.y & 3) << 2) | (cell.x & 3)) ^ (block & 15)
	var ranks = PAIR_RANK if pair else SHAPE_RANK
	var rank = (int(ranks[slot]) + (block >> 8)) & 15
	return (rank + jitter) / 16.0

static func chunk_footprint(bounds: Rect2i) -> Rect2i:
	if not bounds.has_area():
		return Rect2i()
	var first = Vector2i(floor_div(bounds.position.x, CHUNK_SIZE), floor_div(bounds.position.y, CHUNK_SIZE))
	var last = Vector2i(floor_div(bounds.end.x - 1, CHUNK_SIZE), floor_div(bounds.end.y - 1, CHUNK_SIZE))
	return Rect2i(first, last - first + Vector2i.ONE)
