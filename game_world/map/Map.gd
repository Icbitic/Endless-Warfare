extends Node2D

# Composition boundary for world views. Construction goes to the simulation server.
var session: GameSession
var is_pen_down: bool = false:
	set(value):
		is_pen_down = value
		if renderer: renderer.editing_terrain = value
var pen_tile: int = WorldTypes.Tile.LAND
var _loading: Label
@onready var renderer: WorldRenderer = $Renderer

func _ready() -> void:
	renderer.editing_terrain = is_pen_down
	var overlay = CanvasLayer.new()
	add_child(overlay)
	_loading = Label.new()
	_loading.position = Vector2(16, 48)
	_loading.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading.add_theme_color_override("font_shadow_color", Color.BLACK)
	_loading.add_theme_constant_override("shadow_offset_x", 1)
	_loading.add_theme_constant_override("shadow_offset_y", 1)
	_loading.hide()
	overlay.add_child(_loading)

func bind_session(value: GameSession):
	session = value
	session.world_replaced.connect(_world_replaced)
	if session.world:
		_world_replaced(session.world)

func _world_replaced(world: WorldData):
	renderer.bind_world(world,"user://charts")

func _process(_delta: float) -> void:
	_loading.hide()
	if session and renderer.world and renderer.world == session.world and session.world.is_streamed():
		var area = renderer.visible_cell_rect()
		session.terrain_stream.request_view(renderer.terrain_interest())
		if area.size.x <= GameProtocol.MAP_SPAN-512 and area.size.y <= GameProtocol.MAP_SPAN-512:
			session.map_stream.request_view(area)
		if renderer.overview_active:
			if is_pen_down or not renderer.has_overview_image():
				_loading.text = "Zoom in to build" if is_pen_down else "Preparing landscape overview…"
				_loading.show()
			return
		if not session.world.is_area_loaded(area) and (session.terrain_stream.last_error != OK or not renderer.overview_presented):
			_loading.text = "Loading terrain…" if session.terrain_stream.last_error == OK else "Unable to load this area"
			_loading.show()

func set_cell(x: int, y: int, tile: int) -> Error:
	if not session or not renderer.world or renderer.world != session.world:
		return ERR_UNCONFIGURED
	return session.request_command({"type": "place_tile", "position": [x, y], "tile": tile})

func paint_at_world_position(world_position: Vector2) -> void:
	# The camera classifies a completed click before the editor sends an intent.
	# A plain navigation drag can therefore never paint its starting cell.
	if is_pen_down and not renderer.overview_active:
		var cell = renderer.cell_origin + Vector2i((to_local(world_position) / WorldTypes.CELL_SIZE).floor())
		set_cell(cell.x, cell.y, pen_tile)
