class_name WorldTypes
extends RefCounted

# Built-in IDs are pinned by the world manifest and generated native rules.
enum Layer { TERRAIN, PATH, FLOOR, FENCE, WALL, PLANT }
enum WaterBody { OCEAN, POND }
enum Tile {
	LAND, WATER, DIRT_ROAD, STONE_ROAD, CEMENT_ROAD,
	CLEAN_FLOOR, CRACKED_FLOOR, CRACKED_FLOOR2, FENCE,
	WALL, TREE, DEAD_TREE, BUSH, MUD, BRIDGE,
	TILLED_SOIL, YOUNG_CROPS, RIPE_CROPS, SAND, WET_SAND
}
const CELL_SIZE = 8
const CHUNK_SIZE = 32
const MAX_WORLD_SIZE = 4096
# Practical address range with headroom for region/feature halo arithmetic.
# Zero map size selects ocean addressing; it is never used as a finite extent.
const OCEAN_COORD_LIMIT = 1000000000

static func floor_div(value: int, divisor: int) -> int:
	@warning_ignore("integer_division")
	var result = value / divisor
	return result - 1 if value < 0 and value % divisor != 0 else result

static func coordinate_hash(x: int, y: int, salt: int) -> int:
	var value = (x * 73856093 ^ y * 19349663 ^ salt * 83492791) & 0x7fffffff
	value = ((value ^ (value >> 16)) * 0x45d9f3b) & 0x7fffffff
	return value ^ (value >> 16)

static func chunk_footprint(bounds: Rect2i) -> Rect2i:
	if not bounds.has_area():
		return Rect2i()
	var first = Vector2i(floor_div(bounds.position.x, CHUNK_SIZE), floor_div(bounds.position.y, CHUNK_SIZE))
	var last = Vector2i(floor_div(bounds.end.x - 1, CHUNK_SIZE), floor_div(bounds.end.y - 1, CHUNK_SIZE))
	return Rect2i(first, last - first + Vector2i.ONE)
