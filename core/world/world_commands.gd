class_name WorldCommands
extends RefCounted

# All gameplay edits use this boundary; views only observe the resulting data.
static func place_tile(world: WorldData, pos: Vector2i, tile: int) -> Error:
	if not world.contains(pos) or not world.content.is_valid(tile):
		return ERR_INVALID_PARAMETER
	if not world.is_area_loaded(Rect2i(pos - Vector2i.ONE, Vector2i.ONE * 3)):
		return ERR_UNAVAILABLE
	var layer = world.content.layer_for(tile)
	var terrain = world.get_cell(pos.x, pos.y, WorldTypes.Layer.TERRAIN)
	var bridge = layer == WorldTypes.Layer.PATH and world.content.flag(tile, "spans_water") and world.content.flag(terrain, "supports_bridges")
	if layer != WorldTypes.Layer.TERRAIN and not bridge and not world.content.flag(terrain, "supports_objects"):
		return ERR_CANT_CREATE
	var changes = {}
	if layer == WorldTypes.Layer.WALL:
		_clear_objects(world, Rect2i(pos, Vector2i.ONE), changes)
	elif layer == WorldTypes.Layer.TERRAIN and not world.content.flag(tile, "supports_objects"):
		_clear_objects(world, Rect2i(pos - Vector2i.ONE, Vector2i.ONE * 3), changes)
	changes[Vector3i(pos.x, pos.y, layer)] = tile
	if not world.can_record_edits(changes.keys()):
		return ERR_OUT_OF_MEMORY
	world.begin_batch()
	for address in changes:
		world.set_cell(address.x, address.y, address.z, changes[address])
	world.end_batch()
	return OK

static func _clear_objects(world: WorldData, area: Rect2i, changes: Dictionary):
	area = area.intersection(Rect2i(0, 0, world.map_size, world.map_size))
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			for layer in range(WorldTypes.Layer.PATH, WorldTypes.Layer.PLANT + 1):
				if world.has_cell(x, y, layer):
					changes[Vector3i(x, y, layer)] = -1
