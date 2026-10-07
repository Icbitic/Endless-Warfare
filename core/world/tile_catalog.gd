class_name TileCatalog
extends RefCounted

# Stable gameplay IDs are independent of atlas source IDs and scene paths.
const LEGACY_CORE_COUNT = 14
const DEFINITIONS = [
	["LAND", 0, 0], ["WATER", 0, 1],
	["DIRT_ROAD", 1, 0], ["STONE_ROAD", 1, 1],
	["CEMENT_ROAD", 1, 2], ["MUD_ROAD", 1, 3],
	["CLEAN_FLOOR", 2, 0], ["CRACKED_FLOOR", 2, 1], ["CRACKED_FLOOR2", 2, 2],
	["WOODDEN_FENCE", 3, 0], ["BLACK_WALL", 4, 0],
	["TREE", 5, 0], ["DEAD_TREE", 5, 1], ["BUSH", 5, 2],
	# Ground reuses the original mud art from the path atlas. The old path ID
	# remains readable; gameplay layers need not match artwork atlas groups.
	["MUD", 0, 3, WorldTypes.Layer.PATH],
	# Dedicated overlay uses the original bridge sprites, not terrain painting.
	["BRIDGE", 1, -1],
	# Field soil and crops have separate layers for future cultivation systems.
	# Their connected rows reuse the original atlas through TileVisuals.
	["TILLED_SOIL", 2, -1], ["YOUNG_CROPS", 5, -1], ["RIPE_CROPS", 5, -1],
	["SAND", 0, -1], ["WET_SAND", 0, -1]
]

static func is_valid(tile: int) -> bool:
	return tile >= 0 and tile < DEFINITIONS.size()

static func layer_for(tile: int) -> int:
	return DEFINITIONS[tile][1] if is_valid(tile) else -1

static func source_for(tile: int) -> int:
	return DEFINITIONS[tile][2] if is_valid(tile) else -1

static func visual_layer_for(tile: int) -> int:
	if not is_valid(tile):
		return -1
	return DEFINITIONS[tile][3] if DEFINITIONS[tile].size() > 3 else layer_for(tile)

static func name_for(tile: int) -> String:
	return DEFINITIONS[tile][0] if is_valid(tile) else "UNKNOWN"
