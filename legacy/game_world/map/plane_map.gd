class_name PlaneMap
extends TileMapLayer

var world_data: WorldData
var layer_index: int = 0

# Atlas sources retain the old tile IDs. Metadata preserves the original
# autotile masks and weighted variants, which Godot 4 no longer imports.
func paint_cell(x, y, tile, flip_x = false, flip_y = false, transpose = false, autotile_coord = Vector2()):
	var coords = Vector2i(x, y)
	if tile < 0:
		erase_cell(coords)
		return OK
	if not tile_set.has_source(tile):
		return ERR_DOES_NOT_EXIST
	var source = tile_set.get_source(tile)
	var atlas_coords = Vector2i(autotile_coord)
	if not source.has_tile(atlas_coords):
		atlas_coords = source.get_meta("icon", Vector2i.ZERO)
	var alternative = 0
	if flip_x:
		alternative |= TileSetAtlasSource.TRANSFORM_FLIP_H
	if flip_y:
		alternative |= TileSetAtlasSource.TRANSFORM_FLIP_V
	if transpose:
		alternative |= TileSetAtlasSource.TRANSFORM_TRANSPOSE
	set_cell(coords, tile, atlas_coords, alternative)
	return OK

func get_tile(x, y):
	return get_cell_source_id(Vector2i(x, y))

func update_bitmask_region():
	for coords in get_used_cells():
		_update_autotile(coords)

func update_bitmask_area(pos):
	for x in range(int(pos.x) - 1, int(pos.x) + 2):
		for y in range(int(pos.y) - 1, int(pos.y) + 2):
			_update_autotile(Vector2i(x, y))

func _update_autotile(coords: Vector2i):
	var tile = get_cell_source_id(coords)
	if tile < 0:
		return
	var source = tile_set.get_source(tile)
	if not source.has_meta("variants"):
		return
	var mode = source.get_meta("bitmask_mode")
	var neighbors = []
	for y in range(-1, 2):
		for x in range(-1, 2):
			var neighbor = coords + Vector2i(x, y)
			var source_id = TileCatalog.source_for(world_data.get_cell(neighbor.x, neighbor.y, layer_index)) if world_data else get_cell_source_id(neighbor)
			neighbors.append(source_id == tile)
	var mask = 0
	if mode == 0: # Godot 3 BITMASK_2X2.
		for corner in [[0, 1, 3], [2, 1, 5], [6, 3, 7], [8, 5, 7]]:
			if neighbors[corner[0]] and neighbors[corner[1]] and neighbors[corner[2]]:
				mask |= 1 << corner[0]
	else:
		for i in range(9):
			if neighbors[i]:
				mask |= 1 << i
		if mode == 1: # Godot 3 BITMASK_3X3_MINIMAL.
			for corner in [[0, 1, 3], [2, 1, 5], [6, 3, 7], [8, 5, 7]]:
				if not (neighbors[corner[1]] and neighbors[corner[2]]):
					mask &= ~(1 << corner[0])
	var variants = source.get_meta("variants")
	var choices = variants.get(mask, [])
	if choices.is_empty():
		# The original road/fence sets only encode cardinal connections.
		choices = variants.get(mask & 186, []) if mode != 0 else []
	var atlas_coords = source.get_meta("icon", Vector2i.ZERO)
	if not choices.is_empty():
		atlas_coords = choices[posmod(hash(coords), choices.size())]
	set_cell(coords, tile, atlas_coords, get_cell_alternative_tile(coords))
