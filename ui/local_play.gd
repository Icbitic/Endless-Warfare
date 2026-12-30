extends Control

# Only the standalone export starts a private world. Its service watches the
# client PID so closing the window and unexpected client exits both shut it down.
const EMBLEM = preload("res://asset/branding/ebbwoven-256.png")
const PIXEL = preload("res://fonts/pixel_font.tres")
const STAGES = {
	"Preparing private PostgreSQL": ["Preparing your island", 1],
	"Starting PostgreSQL": ["Opening the world", 2],
	"Starting gateway": ["Opening the world", 3],
	"Waiting for previous local host leases to expire": ["Resuming your world", 4],
	"Starting host-1": ["Starting the simulation", 5],
}
var _status_path: String
var _service: int
var _game
var _message = "Finding your island"
var _step = 0
var _failed = false
var _clock = 0.0
var _next_poll = 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	var save = OS.get_user_data_dir().path_join("World-5")
	var executable = OS.get_executable_path()
	var helper = executable.get_base_dir().path_join("../Resources/Local/ew-server").simplify_path()
	var pid = str(OS.get_process_id())
	_status_path = save.path_join("launch-" + pid + ".json")
	if DirAccess.make_dir_recursive_absolute(save) != OK:
		_fail("Could not open the save folder.")
		return
	if FileAccess.file_exists(_status_path):
		DirAccess.remove_absolute(_status_path)
	_service = OS.create_process(helper, ["--local", pid, save])
	if _service < 0:
		_fail("The local world service is missing. Reinstall the game.")


func _process(delta: float) -> void:
	_clock += delta
	if _clock < _next_poll: return
	_next_poll = _clock + 0.15
	if visible: queue_redraw()
	var state = null
	if FileAccess.file_exists(_status_path):
		state = JSON.parse_string(FileAccess.get_file_as_string(_status_path))
	if state is Dictionary and state.get("stage") == "error":
		_fail(state.message)
		return
	if not OS.is_process_running(_service):
		_fail("The local world stopped. Please reopen the game.")
		return
	if not visible:
		_next_poll = _clock + 2.0
		return
	if _clock > 120.0:
		_fail("The world took too long to load. Please reopen the game.")
		return
	if not state is Dictionary: return
	if not _game:
		if state.stage == "ready":
			Settings.server_address = "127.0.0.1"
			Settings.server_port = int(state.port)
			Settings.server_tls = false
			_message = "Joining your island"
			_step = 6
			_game = load("res://Main.tscn").instantiate()
			_game.game_ready.connect(_frame_arrival, CONNECT_ONE_SHOT)
			get_tree().current_scene.add_child(_game)
			_game.camera.input_enabled = false
		elif STAGES.has(state.stage):
			_message = STAGES[state.stage][0]
			_step = STAGES[state.stage][1]
	elif _game.session.world:
		_message = "Drawing the coastline"
		_step = 7
		var chart = _game.map.renderer.chart_progress()
		if chart < 1.0:
			_message = "Charting the world  %d%%" % floori(chart*100.0)
		elif _game.map.renderer.has_complete_coverage(false):
			set_process(false)
			await _game.map.renderer.prepare_wide_view()
			set_process(true)
			_game.camera.input_enabled = not Console.is_focus
			hide()
			GameLogger.info("Local chart pages from package %d" % _game.session.world.pages.packaged_pages)
			GameLogger.info("Local island ready at %s after %d ms" % [
				_game.session.home.get("center"), Time.get_ticks_msec()])


func _frame_arrival() -> void:
	frame_rainforest(_game.camera, _game.session.world)


static func frame_rainforest(camera: WorldCamera, world: WorldData) -> void:
	# Open on the tree line while the loading screen is still up. The
	# island claim and the Home key keep the actual clearing centre.
	var climate = WorldClimate.normals(Vector2(camera.home_cell), world.climate_seed)
	if climate.biome != WorldClimate.Biome.TROPICAL: return
	var profile: Dictionary = world.generation_info.profile
	if profile.tree_density <= 0.0 or profile.rainforest_density <= 0.0: return
	var edge = Vector2(1, -1) * profile.starting_clearance * WorldTypes.CELL_SIZE
	var zoom = Vector2.ONE * (2.0 * WorldTypes.PIXELS_PER_UNIT)
	camera.restore_view(camera.position + edge, zoom, camera.cell_origin)


func _fail(message: String) -> void:
	_failed = true
	_message = message
	set_process(false)
	show()
	queue_redraw()
	push_error(message)


func _gui_input(event: InputEvent) -> void:
	if _failed and event is InputEventMouseButton and event.pressed:
		OS.shell_open(_status_path.get_base_dir())


func _line(text: String, y: int, points: int, colour: Color) -> void:
	draw_string(PIXEL, Vector2(0, y), text, HORIZONTAL_ALIGNMENT_CENTER, size.x, points, colour)


func _draw() -> void:
	var middle = Vector2i(size * 0.5)
	var water = middle.y + 6
	draw_rect(Rect2(Vector2.ZERO, size), Color("031238"))
	draw_rect(Rect2(0, water, size.x, size.y - water), Color("0c263c"))
	draw_rect(Rect2(0, water, size.x, 2), Color("26606b"))
	for i in range(36):
		var x = posmod(i * 353 + int(_clock * 3.0) * (1 + i % 2), int(size.x) + 80) - 80
		var y = water + 6 + i * 31 % 84
		draw_rect(Rect2(x, y, 12 + i * 17 % 52, 2), Color("173f55"))
	draw_texture(EMBLEM, Vector2(middle.x - 128, water - 245))
	_line(ProjectSettings.get_setting("application/config/name"), water + 105, 74, Color("ffebbc"))
	_line(_message, water + 165, 32, Color("c2ddd2"))
	if _failed:
		_line("Click to open the save folder", water + 214, 26, Color("ffc865"))
		return
	for i in range(8):
		var colour = Color("efb348") if i < _step else Color("305763")
		if i == _step and int(_clock * 3.0) % 2 == 0: colour = Color("ffe5a1")
		draw_rect(Rect2(middle.x - 110 + 28 * i, water + 194, 24, 6), colour)
	_line("Drag to move    •    Scroll to zoom    •    Home to return    •    L for light    •    M for sound", int(size.y) - 48, 25, Color("97baba"))
