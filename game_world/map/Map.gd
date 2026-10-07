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

func _unhandled_input(event: InputEvent):
	# A navigation drag/chord must never paint, regardless of node input order.
	if is_pen_down and not Input.is_action_pressed("camera_pan") and event.is_action_pressed("construct", false, true):
		var cell = Vector2i((get_local_mouse_position() / WorldTypes.CELL_SIZE).floor())
		set_cell(cell.x, cell.y, pen_tile)
		get_viewport().set_input_as_handled()
