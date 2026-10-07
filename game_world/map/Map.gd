extends Node2D

# Composition boundary for world views. Gameplay rules live in WorldCommands.
signal cell_set(pos: Vector3i, tile: int)
var session: GameSession
var is_pen_down: bool = false
var pen_tile: int = WorldTypes.Tile.LAND
@onready var renderer: WorldRenderer = $Renderer

func bind_session(value: GameSession):
	session = value
	session.world_replaced.connect(_world_replaced)
	if session.world:
		_world_replaced(session.world)

func _world_replaced(world: WorldData):
	renderer.bind_world(world)

func set_cell(x: int, y: int, tile: int) -> Error:
	if not session:
		return ERR_UNCONFIGURED
	return session.request_command({"type": "place_tile", "position": [x, y], "tile": tile})

func get_cell(x: int, y: int, layer: int) -> int:
	return session.world.get_cell(x, y, layer) if session and session.world else -1

func paint_at_world_position(world_position: Vector2) -> void:
	# The camera classifies a completed click before the editor sends an intent.
	# A plain navigation drag can therefore never paint its starting cell.
	if is_pen_down:
		var cell = Vector2i((to_local(world_position) / WorldTypes.CELL_SIZE).floor())
		set_cell(cell.x, cell.y, pen_tile)
