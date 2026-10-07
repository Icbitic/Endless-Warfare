extends Node2D

# Compatibility facade for scenes that used the original Navigation node.
# New gameplay systems receive the session's WorldPathfinder directly.
var pathfinder = WorldPathfinder.new()

func bind_world(world: WorldData):
	pathfinder.bind_world(world)

func search_path(start: Vector2, end: Vector2, _optimize: bool = true):
	var result = pathfinder.find_path(Vector2i(start), Vector2i(end))
	var pixels = PackedVector2Array()
	for point in result.path:
		pixels.append(point * WorldTypes.CELL_SIZE)
	return pixels
