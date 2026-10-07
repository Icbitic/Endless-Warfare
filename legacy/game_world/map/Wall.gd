extends PlaneMap

var GlobalNavigation
@onready var Shadow = get_parent().get_node("Shadow")

func paint_cell(x, y, tile, flip_x = false, flip_y = false, transpose = false, autotile_coord = Vector2()):
	if tile != -1 and tile != Settings.BLACK_WALL:
		return ERR_DOES_NOT_EXIST
	super.paint_cell(x, y, -1 if tile == -1 else 0, flip_x, flip_y, transpose, autotile_coord)
	if GlobalNavigation:
		if tile == -1:
			GlobalNavigation.add_cell(x, y)
		else:
			GlobalNavigation.remove_cell(x, y)
	for dx in range(2):
		for dy in range(2):
			update_shadow(x + dx, y + dy)
	return OK

func update_shadow(x, y):
	if not is_instance_valid(Shadow):
		return
	if get_tile(x, y) != -1:
		Shadow.paint_cell(x, y, -1)
		return
	var left = get_tile(x - 1, y) != -1
	var above = get_tile(x, y - 1) != -1
	var diagonal = get_tile(x - 1, y - 1) != -1
	var index = int(left) | (int(above) << 1) | (int(diagonal) << 2)
	var shadow_tiles = [-1, 0, 2, 7, 1, 5, 3, 7]
	Shadow.paint_cell(x, y, shadow_tiles[index])
