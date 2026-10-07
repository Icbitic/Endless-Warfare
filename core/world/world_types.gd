class_name WorldTypes
extends RefCounted

# IDs are part of the save format. Append IDs; never reorder existing entries.
enum Layer { TERRAIN, PATH, FLOOR, FENCE, WALL, PLANT }
enum Tile {
	LAND, WATER, DIRT_ROAD, STONE_ROAD, CEMENT_ROAD, MUD_ROAD,
	CLEAN_FLOOR, CRACKED_FLOOR, CRACKED_FLOOR2, WOODDEN_FENCE,
	BLACK_WALL, TREE, DEAD_TREE, BUSH, MUD, BRIDGE,
	TILLED_SOIL, YOUNG_CROPS, RIPE_CROPS, SAND, WET_SAND
}
const CELL_SIZE = 8
const CHUNK_SIZE = 32
const MAX_WORLD_SIZE = 4096
