extends Node

signal game_saved
signal game_loaded
signal game_ready

@export var auto_start: bool = true
@export var mod_roots: Array[String] = ["res://mods", "user://mods"]
@onready var session: GameSession = $Session
@onready var map = $World/Map
@onready var camera: WorldCamera = $Camera2D
@onready var mod_manager: ModManager = $PacksManager
@onready var desktop_shortcuts: DesktopShortcuts = $DesktopShortcuts
var _busy: bool = false
var _mods_ready: bool = true
var _closing: bool = false
var _previous_window_mode: Window.Mode = Window.MODE_WINDOWED

func _ready():
	get_tree().auto_accept_quit = false
	desktop_shortcuts.close_requested.connect(request_close)
	desktop_shortcuts.save_requested.connect(_save_shortcut)
	desktop_shortcuts.fullscreen_requested.connect(_toggle_fullscreen)
	map.bind_session(session)
	camera.world_clicked.connect(map.paint_at_world_position)
	Console.toggled.connect(_console_toggled)
	_console_toggled(Console.is_focus)
	session.world_replaced.connect(_world_replaced)
	session.status_changed.connect(Console.write_line)
	session.network.connection_status.connect(Console.write_line)
	$DebugCommands.bind_game(self)
	var mod_error = mod_manager.configure_session(session, mod_roots)
	if mod_error != OK:
		_mods_ready = false
		Settings.save_before_quit = false
		Console.write_line("Could not load mods: " + mod_manager.last_error)
	if auto_start:
		call_deferred("start_game")

func start_game():
	if _busy or not _mods_ready:
		return
	_busy = true
	var path = Settings.saven_path.path_join(SaveService.FILE_NAME)
	if FileAccess.file_exists(path) or FileAccess.file_exists(Settings.saven_path.path_join("saven.ews")):
		var result = load_game()
		if result != OK:
			Console.write_line("Could not load save; the original file was preserved. Error " + str(result))
			# Show a fresh world without overwriting a corrupt/unsupported save on exit.
			Settings.save_before_quit = false
			await session.new_world(Settings.map_size, Settings.world_seed)
	else:
		await session.new_world(Settings.map_size, Settings.world_seed)
	_busy = false
	game_ready.emit()

func _world_replaced(world: WorldData):
	camera.configure(world.map_size)

func save_game() -> Error:
	if not session.is_authority() or not session.world:
		return ERR_UNAUTHORIZED
	var camera_data = {"position": [camera.position.x, camera.position.y], "zoom": [camera.zoom.x, camera.zoom.y]}
	session.mod_runtime.synchronize()
	var error = SaveService.save_game(Settings.saven_path, session.world, camera_data, session.tick, session.paused)
	if error == OK:
		game_saved.emit()
	return error

func load_game() -> Error:
	if not session.is_authority():
		return ERR_UNAUTHORIZED
	var result = SaveService.load_game(Settings.saven_path, session.content) if FileAccess.file_exists(Settings.saven_path.path_join(SaveService.FILE_NAME)) else LegacySaveImporter.import_game(Settings.saven_path, session.content)
	if result.error != OK:
		return result.error
	# Validation succeeds before any live state is replaced.
	session.paused = result.paused
	var error = session.replace_world(result.world, result.tick)
	if error != OK:
		return error
	if not result.camera.is_empty():
		camera.restore_view(Vector2(result.camera.position[0], result.camera.position[1]), Vector2(result.camera.zoom[0], result.camera.zoom[1]))
	game_loaded.emit()
	return OK

func _notification(what):
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		request_close()

func request_close() -> void:
	if _closing:
		return
	_closing = true
	camera.cancel_controls()
	if Settings.save_before_quit and session and session.world and session.is_authority() and not session.world_origin_remote:
		var error = save_game()
		if error != OK:
			push_warning("Save failed with error " + str(error))
	get_tree().quit()

func _save_shortcut() -> void:
	camera.cancel_controls()
	var error = save_game() if not _busy else ERR_BUSY
	Console.write_line("Game saved." if error == OK else "Could not save game. Error " + str(error))

func _toggle_fullscreen() -> void:
	camera.cancel_controls()
	var window := get_window()
	if window.mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]:
		window.mode = _previous_window_mode
	else:
		_previous_window_mode = window.mode
		window.mode = Window.MODE_FULLSCREEN

func _console_toggled(open: bool) -> void:
	camera.input_enabled = not open
